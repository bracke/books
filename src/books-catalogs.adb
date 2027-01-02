with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Unchecked_Deallocation;
with Hostkit.Fs;
with Http_Client.Cancellation;
with Http_Client.Clients;
with Http_Client.Errors;
with Http_Client.Headers;
with Http_Client.Requests;
with Http_Client.Responses;
with Http_Client.Types;
with Http_Client.URI;

package body Books.Catalogs is
   use type Http_Client.Errors.Result_Status;

   User_Agent : constant String := "Books-EPUB-reader/0.1";

   type Job is record
      Serial : Natural := 0;
      By : Owner := 1;
      Kind : Request_Kind := Page;
      Address, Description, Terms, Folder, Name : Unbounded_String;
   end record;

   Token : aliased Http_Client.Cancellation.Cancellation_Token;

   protected Mailbox is
      procedure Put (Item : Job; Start : out Boolean);
      --  The next job, or Got False, and then the worker ends.
      procedure Next (Item : out Job; Got : out Boolean);
      procedure Give (Result : Answer; Serial : Natural);
      procedure Take (By : Owner; Result : out Answer; Got : out Boolean);
      procedure Forget;
      function Asker return Natural;
      function Kind return Request_Kind;
      function Answered return Boolean;
      function Busy return Boolean;
      procedure Set_Progress (Written, Total : Interfaces.Unsigned_64);
      procedure Get_Progress (Written, Total : out Interfaces.Unsigned_64);
      procedure Set_Network (Fetch : Fetch_Access; Save : Save_Access);
      procedure Get_Network (Fetch : out Fetch_Access; Save : out Save_Access);
   private
      Waiting : Job;
      Has_Job, Running, Ready : Boolean := False;
      Serial : Natural := 0;
      Latest : Answer;
      --  Who made the newest request, 0 once forgotten; what it was.
      Asked_By : Natural := 0;
      Asked : Request_Kind := Page;
      Done_Bytes, All_Bytes : Interfaces.Unsigned_64 := 0;
      Fetcher : Fetch_Access := Catalogs.Fetch'Access;
      Saver : Save_Access := Catalogs.Save'Access;
   end Mailbox;

   protected body Mailbox is
      procedure Put (Item : Job; Start : out Boolean) is
      begin
         Serial := Serial + 1;
         Waiting := Item;
         Waiting.Serial := Serial;
         Has_Job := True;
         Ready := False;
         Asked_By := Item.By;
         Asked := Item.Kind;
         Start := not Running;
         Running := True;
      end Put;

      procedure Next (Item : out Job; Got : out Boolean) is
      begin
         Got := Has_Job;
         Item := Waiting;
         Has_Job := False;
         Running := Got;
         Done_Bytes := 0;
         All_Bytes := 0;
      end Next;

      procedure Give (Result : Answer; Serial : Natural) is
      begin
         if Serial = Mailbox.Serial then
            Latest := Result;
            Ready := True;
         end if;
      end Give;

      procedure Take (By : Owner; Result : out Answer; Got : out Boolean) is
      begin
         Got := Ready and then By = Asked_By;
         Result := Latest;
         if Got then
            Ready := False;
            Asked_By := 0;
         end if;
      end Take;

      procedure Forget is
      begin
         Serial := Serial + 1;
         Has_Job := False;
         Ready := False;
         Asked_By := 0;
      end Forget;

      function Asker return Natural is (Asked_By);
      function Kind return Request_Kind is (Asked);
      function Answered return Boolean is (Ready);
      function Busy return Boolean is (Running or else Has_Job);

      procedure Set_Progress (Written, Total : Interfaces.Unsigned_64) is
      begin
         Done_Bytes := Written;
         All_Bytes := Total;
      end Set_Progress;

      procedure Get_Progress (Written, Total : out Interfaces.Unsigned_64) is
      begin
         Written := Done_Bytes;
         Total := All_Bytes;
      end Get_Progress;

      procedure Set_Network (Fetch : Fetch_Access; Save : Save_Access) is
      begin
         Fetcher := Fetch;
         Saver := Save;
      end Set_Network;

      procedure Get_Network (Fetch : out Fetch_Access; Save : out Save_Access) is
      begin
         Fetch := Fetcher;
         Save := Saver;
      end Get_Network;
   end Mailbox;

   function Of_Status (Status : Http_Client.Errors.Result_Status; Code : Natural) return Outcome is
     (if Status = Http_Client.Errors.Cancelled then Cancelled
      elsif Status = Http_Client.Errors.Response_Too_Large then Too_Large
      elsif Code >= 400 then Refused
      elsif Status = Http_Client.Errors.Write_Failed then Write_Failed
      else Network_Failed);

   function Report (Written, Total : Interfaces.Unsigned_64) return Http_Client.Errors.Result_Status is
   begin
      Mailbox.Set_Progress (Written, Total);
      return (if Http_Client.Cancellation.Is_Cancelled (Token) then Http_Client.Errors.Cancelled
              else Http_Client.Errors.Ok);
   end Report;

   function Configuration return Http_Client.Clients.Client_Configuration is
      Result : Http_Client.Clients.Client_Configuration := Http_Client.Clients.Default_Client_Configuration;
      Added : constant Http_Client.Errors.Result_Status :=
        Http_Client.Headers.Add (Result.Default_Headers, "User-Agent", User_Agent);
      pragma Unreferenced (Added);
   begin
      Result.Execution.Timeouts := (Connect => 10_000, Read => 20_000, Write => 10_000);
      Result.Execution.Protocol_Policy := Http_Client.Clients.Force_HTTP_1_1;
      return Result;
   end Configuration;

   procedure Fetch (Address : String; Text, Final : out Unbounded_String; Status : out Natural; Result : out Outcome)
   is
      Item : Http_Client.Clients.Client;
      Link : Http_Client.URI.URI_Reference;
      Request : Http_Client.Requests.Request;
      Reply : Http_Client.Clients.Redirect_Result;
      Headers : Http_Client.Headers.Header_List := Http_Client.Headers.Empty;
      Options : Http_Client.Clients.Execution_Options := Configuration.Execution;
      Done : Http_Client.Errors.Result_Status;
   begin
      Text := Null_Unbounded_String;
      Final := To_Unbounded_String (Address);
      Status := 0;
      Result := Network_Failed;
      Options.Max_Response_Size := OPDS.Max_Feed + 65_536;
      Options.Max_Body_Size := OPDS.Max_Feed;
      Options.Cancellation := Token'Access;
      if Http_Client.Clients.Initialize (Item, Configuration) /= Http_Client.Errors.Ok
        or else Http_Client.URI.Parse (Address, Link) /= Http_Client.Errors.Ok
        or else Http_Client.Headers.Add
          (Headers, "Accept", "application/atom+xml, application/opds+json, application/xml;q=0.9, */*;q=0.5")
          /= Http_Client.Errors.Ok
        or else Http_Client.Requests.Create (Http_Client.Types.GET, Link, Request, Headers) /= Http_Client.Errors.Ok
      then
         return;
      end if;
      Done := Http_Client.Clients.Execute_Following_Redirects (Item, Request, Reply, Options);
      Status := Http_Client.Responses.Status_Code (Reply.Final_Response);
      if Done /= Http_Client.Errors.Ok then
         Result := Of_Status (Done, Status);
      elsif Status = 200 then
         Text := To_Unbounded_String (Http_Client.Responses.Response_Body (Reply.Final_Response));
         if Http_Client.URI.Image (Reply.Final_URI) /= "" then
            Final := To_Unbounded_String (Http_Client.URI.Image (Reply.Final_URI));
         end if;
         Result := Catalogs.Done;
      else
         Result := Refused;
      end if;
   exception
      when others =>
         Result := Network_Failed;
   end Fetch;

   procedure Save (Address, Path : String; Status : out Natural; Result : out Outcome) is
      Item : Http_Client.Clients.Client;
      Options : Http_Client.Clients.Download_Options := Http_Client.Clients.Default_Download_Options;
      Reply : Http_Client.Clients.Download_Result;
      Done : Http_Client.Errors.Result_Status;
   begin
      Status := 0;
      Result := Network_Failed;
      Options.Max_Download_Size := Max_Download;
      Options.Require_Success_Status := True;
      Options.File_Mode := Http_Client.Clients.Replace_Atomically;
      Options.Durability := Http_Client.Clients.File_Durability_Sync_Data_And_Directory;
      Options.Progress_Callback := Report'Access;
      Options.Progress_Interval_Bytes := 65_536;
      Options.Cancellation := Token'Access;
      if Http_Client.Clients.Initialize (Item, Configuration) /= Http_Client.Errors.Ok then
         return;
      end if;
      Done := Http_Client.Clients.Download_To_File (Item, Address, Path, Reply, Options);
      Status := Reply.HTTP_Status_Code;
      Result := (if Done = Http_Client.Errors.Ok and then Status in 200 .. 299 then Catalogs.Done
                 else Of_Status (Done, Status));
   exception
      when others =>
         Result := Network_Failed;
   end Save;

   function Free_Path (Folder, Name : String) return String is
      Dot : constant Natural := Ada.Strings.Fixed.Index (Name, ".", Ada.Strings.Backward);
      Stem : constant String := (if Dot > Name'First then Name (Name'First .. Dot - 1) else Name);
      Extension : constant String := (if Dot > Name'First then Name (Dot .. Name'Last) else "");
      function Taken (Path : String) return Boolean is (not Hostkit.Fs.Entry_Is_Absent (Path));
   begin
      if Folder = "" or else Name = "" then
         return "";
      end if;
      declare
         First : constant String := Ada.Directories.Compose (Folder, Name);
      begin
         if not Taken (First) then
            return First;
         end if;
      end;
      for N in 2 .. 99 loop
         declare
            Path : constant String := Ada.Directories.Compose
              (Folder, Stem & " (" & Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left) & ")" & Extension);
         begin
            if not Taken (Path) then
               return Path;
            end if;
         end;
      end loop;
      return "";
   exception
      when Ada.Directories.Name_Error =>
         return "";
   end Free_Path;

   procedure Run (Item : Job) is
      Fetcher : Fetch_Access;
      Saver : Save_Access;
      Result : Answer := (Kind => Item.Kind, Address => Item.Address, others => <>);
      procedure Page (Address : String) is
         Text, Final : Unbounded_String;
      begin
         Fetcher (Address, Text, Final, Result.HTTP_Status, Result.Result);
         Result.Address := Final;
         if Result.Result = Done and then not OPDS.Read (To_String (Text), To_String (Final), Result.Feed) then
            Result.Result := Not_A_Catalog;
         end if;
      end Page;
   begin
      Mailbox.Get_Network (Fetcher, Saver);
      case Item.Kind is
         when Catalogs.Page =>
            Page (To_String (Item.Address));
         when Search =>
            declare
               Template : Unbounded_String := Item.Address;
            begin
               if Length (Template) = 0 and then Length (Item.Description) > 0 then
                  declare
                     Text, Final : Unbounded_String;
                  begin
                     Fetcher (To_String (Item.Description), Text, Final, Result.HTTP_Status, Result.Result);
                     if Result.Result = Done then
                        Template := To_Unbounded_String (OPDS.Search_Template (To_String (Text), To_String (Final)));
                     end if;
                  end;
               else
                  Result.Result := Done;
               end if;
               if Result.Result /= Done then
                  null;
               elsif Length (Template) = 0 then
                  Result.Result := Not_A_Catalog;
               else
                  Page (OPDS.Search_Address (To_String (Template), To_String (Item.Terms)));
               end if;
            end;
         when Download =>
            declare
               Path : constant String := Free_Path (To_String (Item.Folder), To_String (Item.Name));
            begin
               if Path = "" then
                  Result.Result := Write_Failed;
               else
                  Saver (To_String (Item.Address), Path, Result.HTTP_Status, Result.Result);
                  Result.Path := To_Unbounded_String (Path);
               end if;
            end;
      end case;
      Mailbox.Give (Result, Item.Serial);
   exception
      when others =>
         Result.Result := Network_Failed;
         Mailbox.Give (Result, Item.Serial);
   end Run;

   task type Worker with Storage_Size => 32 * 1_048_576, Secondary_Stack_Size => 16 * 1_048_576;
   type Worker_Access is access Worker;
   procedure Free is new Ada.Unchecked_Deallocation (Worker, Worker_Access);
   Last_Worker : Worker_Access;

   task body Worker is
      Item : Job;
      Got : Boolean;
   begin
      loop
         Mailbox.Next (Item, Got);
         exit when not Got;
         Http_Client.Cancellation.Reset (Token);
         Run (Item);
      end loop;
   end Worker;

   procedure Put (Item : Job) is
      Start : Boolean;
   begin
      --  What runs now is no longer wanted.
      Http_Client.Cancellation.Cancel (Token);
      Mailbox.Put (Item, Start);
      if Start then
         if Last_Worker /= null and then Last_Worker'Terminated then
            Free (Last_Worker);
         end if;
         Last_Worker := new Worker;
      end if;
   end Put;

   procedure Open (By : Owner; Address : String) is
   begin
      Put ((Kind => Page, By => By, Address => To_Unbounded_String (Address), others => <>));
   end Open;

   procedure Search (By : Owner; Template, Description, Terms : String) is
   begin
      Put ((Kind => Search, By => By, Address => To_Unbounded_String (Template),
            Description => To_Unbounded_String (Description), Terms => To_Unbounded_String (Terms), others => <>));
   end Search;

   procedure Download (By : Owner; Address, Folder, Name : String) is
   begin
      Put ((Kind => Download, By => By, Address => To_Unbounded_String (Address),
            Folder => To_Unbounded_String (Folder),
            Name => To_Unbounded_String (Name), others => <>));
   end Download;

   procedure Cancel is
   begin
      Mailbox.Forget;
      Http_Client.Cancellation.Cancel (Token);
   end Cancel;

   procedure Cancel (By : Owner) is
   begin
      if Mailbox.Asker = By then
         Cancel;
      end if;
   end Cancel;

   function Take (By : Owner; Result : out Answer) return Boolean is
      Got : Boolean;
   begin
      Mailbox.Take (By, Result, Got);
      return Got;
   end Take;

   function Busy return Boolean is (Mailbox.Busy);
   function Waiting (By : Owner) return Boolean is (Mailbox.Asker = By and then not Mailbox.Answered);
   function Waiting_Kind return Request_Kind is (Mailbox.Kind);

   procedure Progress (Written, Total : out Interfaces.Unsigned_64) is
   begin
      Mailbox.Get_Progress (Written, Total);
   end Progress;

   procedure Use_Network (Fetch : Fetch_Access; Save : Save_Access) is
   begin
      Mailbox.Set_Network (Fetch, Save);
   end Use_Network;
end Books.Catalogs;
