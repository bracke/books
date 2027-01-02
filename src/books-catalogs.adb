with Ada.Characters.Handling;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Unchecked_Deallocation;
with Hostkit.Fs;
with Http_Client.Auth;
with Http_Client.Auth.Digest;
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
      --  The request that needed a login, made again once one is given.
      procedure Park (Item : Job);
      procedure Unpark (By : Owner; Item : out Job; Got : out Boolean);
   private
      Parked : Job;
      Has_Parked : Boolean := False;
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

      procedure Park (Item : Job) is
      begin
         Parked := Item;
         Has_Parked := True;
      end Park;

      procedure Unpark (By : Owner; Item : out Job; Got : out Boolean) is
      begin
         Got := Has_Parked and then Parked.By = By;
         Item := Parked;
         if Got then
            Has_Parked := False;
         end if;
      end Unpark;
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

   --  A GET of Address, with Accept and, when given, Authorization.
   function Request_For (Address, Accept_Value, Authorization : String; Request : out Http_Client.Requests.Request)
     return Boolean
   is
      Link : Http_Client.URI.URI_Reference;
      Headers : Http_Client.Headers.Header_List := Http_Client.Headers.Empty;
   begin
      return Http_Client.URI.Parse (Address, Link) = Http_Client.Errors.Ok
        and then Http_Client.Headers.Add (Headers, "Accept", Accept_Value) = Http_Client.Errors.Ok
        and then (Authorization = ""
                  or else Http_Client.Headers.Add (Headers, "Authorization", Authorization) = Http_Client.Errors.Ok)
        and then Http_Client.Requests.Create (Http_Client.Types.GET, Link, Request, Headers) = Http_Client.Errors.Ok;
   end Request_For;

   --  The response's WWW-Authenticate challenges, one a line.
   function Challenges_Of (Item : Http_Client.Responses.Response) return Unbounded_String is
      List : constant Http_Client.Headers.Header_List := Http_Client.Responses.Headers (Item);
      Result : Unbounded_String;
   begin
      for I in 1 .. Http_Client.Headers.Length (List) loop
         if Ada.Characters.Handling.To_Lower (Http_Client.Headers.Name_At (List, I)) = "www-authenticate"
           and then Length (Result) < 8_192
         then
            Append (Result, Http_Client.Headers.Value_At (List, I) & ASCII.LF);
         end if;
      end loop;
      return Result;
   end Challenges_Of;

   procedure Fetch (Address, Authorization : String; Reply : out Exchange) is
      Item : Http_Client.Clients.Client;
      Request : Http_Client.Requests.Request;
      Answered : Http_Client.Clients.Redirect_Result;
      Options : Http_Client.Clients.Execution_Options := Configuration.Execution;
      Done : Http_Client.Errors.Result_Status;
   begin
      Reply := (Final => To_Unbounded_String (Address), others => <>);
      Options.Max_Response_Size := OPDS.Max_Feed + 65_536;
      Options.Max_Body_Size := OPDS.Max_Feed;
      Options.Cancellation := Token'Access;
      if Http_Client.Clients.Initialize (Item, Configuration) /= Http_Client.Errors.Ok
        or else not Request_For
          (Address, "application/atom+xml, application/opds+json, " & OPDS.Authentication_Media
           & ", application/xml;q=0.9, */*;q=0.5", Authorization, Request)
      then
         return;
      end if;
      Done := Http_Client.Clients.Execute_Following_Redirects (Item, Request, Answered, Options);
      Reply.Status := Http_Client.Responses.Status_Code (Answered.Final_Response);
      if Http_Client.URI.Image (Answered.Final_URI) /= "" then
         Reply.Final := To_Unbounded_String (Http_Client.URI.Image (Answered.Final_URI));
      end if;
      if Done /= Http_Client.Errors.Ok then
         Reply.Result := Of_Status (Done, Reply.Status);
         return;
      end if;
      Reply.Media := To_Unbounded_String (Http_Client.Responses.Media_Type (Answered.Final_Response));
      Reply.Challenges := Challenges_Of (Answered.Final_Response);
      if Reply.Status in 200 .. 299
        or else (Reply.Status = 401 and then OPDS.Is_Authentication (To_String (Reply.Media)))
      then
         Reply.Text := To_Unbounded_String (Http_Client.Responses.Response_Body (Answered.Final_Response));
      end if;
      Reply.Result := (if Reply.Status in 200 .. 299 then Catalogs.Done else Refused);
   exception
      when others =>
         Reply.Result := Network_Failed;
   end Fetch;

   procedure Save (Address, Authorization, Path : String; Reply : out Exchange) is
      Item : Http_Client.Clients.Client;
      Request : Http_Client.Requests.Request;
      Options : Http_Client.Clients.Download_Options := Http_Client.Clients.Default_Download_Options;
      Written : Http_Client.Clients.Download_Result;
      Done : Http_Client.Errors.Result_Status;
   begin
      Reply := (Final => To_Unbounded_String (Address), others => <>);
      Options.Max_Download_Size := Max_Download;
      Options.Require_Success_Status := True;
      Options.File_Mode := Http_Client.Clients.Replace_Atomically;
      Options.Durability := Http_Client.Clients.File_Durability_Sync_Data_And_Directory;
      Options.Progress_Callback := Report'Access;
      Options.Progress_Interval_Bytes := 65_536;
      Options.Cancellation := Token'Access;
      if Http_Client.Clients.Initialize (Item, Configuration) /= Http_Client.Errors.Ok
        or else not Request_For (Address, "*/*", Authorization, Request)
      then
         return;
      end if;
      Done := Http_Client.Clients.Execute_To_File (Item, Request, Path, Written, Options);
      Reply.Status := Written.HTTP_Status_Code;
      Reply.Media := To_Unbounded_String (Http_Client.Responses.Media_Type (Written.Response));
      Reply.Challenges := Challenges_Of (Written.Response);
      Reply.Result := (if Done = Http_Client.Errors.Ok and then Reply.Status in 200 .. 299 then Catalogs.Done
                       else Of_Status (Done, Reply.Status));
   exception
      when others =>
         Reply.Result := Network_Failed;
   end Save;

   function Keep (Origin, Secret : String) return Hostkit.Secrets.Outcome is
     (Hostkit.Secrets.Save (Keyring_Service, Origin, Secret, "Books: " & Origin));

   procedure Find (Origin : String; Secret : out Unbounded_String; Result : out Hostkit.Secrets.Outcome) is
   begin
      Hostkit.Secrets.Find (Keyring_Service, Origin, Secret, Result);
   end Find;

   function Drop (Origin : String) return Hostkit.Secrets.Outcome is (Hostkit.Secrets.Forget (Keyring_Service, Origin));

   --  The logins known, a few servers' at most, and the keyring they come
   --  from and go to.
   type Login is record
      Origin, User, Password : Unbounded_String;
      --  Entered, not yet known to work nor kept.
      Fresh : Boolean := False;
      --  The keyring has been asked for it.
      Looked_Up : Boolean := False;
      --  The server's Digest challenge and how often it was answered.
      Digest : Http_Client.Auth.Digest.Challenge;
      Has_Digest : Boolean := False;
      Count : Natural := 0;
   end record;
   Max_Logins : constant := 16;
   type Login_Array is array (1 .. Max_Logins) of Login;

   protected Logins is
      procedure Get (Origin : String; Result : out Login);
      procedure Put (Item : Login);
      --  Digest's next nonce count for Origin.
      procedure Next_Count (Origin : String; Count : out Positive);
      procedure Set_Keyring (Keep : Keep_Access; Find : Find_Access; Drop : Drop_Access);
      procedure Get_Keyring (Keep : out Keep_Access; Find : out Find_Access; Drop : out Drop_Access);
   private
      Known : Login_Array;
      Used : Natural := 0;
      Keeper : Keep_Access := Catalogs.Keep'Access;
      Finder : Find_Access := Catalogs.Find'Access;
      Dropper : Drop_Access := Catalogs.Drop'Access;
   end Logins;

   protected body Logins is
      procedure Get (Origin : String; Result : out Login) is
      begin
         for I in 1 .. Used loop
            if Known (I).Origin = Origin then
               Result := Known (I);
               return;
            end if;
         end loop;
         Result := (Origin => To_Unbounded_String (Origin), others => <>);
      end Get;

      procedure Put (Item : Login) is
      begin
         for I in 1 .. Used loop
            if Known (I).Origin = Item.Origin then
               Known (I) := Item;
               return;
            end if;
         end loop;
         if Used = Max_Logins then
            Known (1 .. Max_Logins - 1) := Known (2 .. Max_Logins);
         else
            Used := Used + 1;
         end if;
         Known (Used) := Item;
      end Put;

      procedure Next_Count (Origin : String; Count : out Positive) is
      begin
         Count := 1;
         for I in 1 .. Used loop
            if Known (I).Origin = Origin then
               Known (I).Count := Known (I).Count + 1;
               Count := Known (I).Count;
            end if;
         end loop;
      end Next_Count;

      procedure Set_Keyring (Keep : Keep_Access; Find : Find_Access; Drop : Drop_Access) is
      begin
         Keeper := Keep;
         Finder := Find;
         Dropper := Drop;
      end Set_Keyring;

      procedure Get_Keyring (Keep : out Keep_Access; Find : out Find_Access; Drop : out Drop_Access) is
      begin
         Keep := Keeper;
         Find := Finder;
         Drop := Dropper;
      end Get_Keyring;
   end Logins;

   function Starts (Text, Prefix : String) return Boolean is
     (Text'Length >= Prefix'Length
      and then Ada.Characters.Handling.To_Lower (Text (Text'First .. Text'First + Prefix'Length - 1)) = Prefix);

   --  The value of a challenge's realm="..." parameter, "" for none.
   function Realm_Of (Challenge : String) return String is
      At_Realm : constant Natural := Ada.Strings.Fixed.Index (Ada.Characters.Handling.To_Lower (Challenge), "realm=""");
   begin
      if At_Realm = 0 then
         return "";
      end if;
      declare
         First : constant Positive := At_Realm + 7;
         Last : constant Natural := Ada.Strings.Fixed.Index (Challenge (First .. Challenge'Last), """");
      begin
         return (if Last = 0 or else Last - First > 200 then "" else Challenge (First .. Last - 1));
      end;
   end Realm_Of;

   --  One request of Address, made again with the login known for its
   --  server where the server asks for one: Basic over https, else Digest
   --  when offered. Need says what a login is wanted for when none worked;
   --  Kept whether a login entered and now known to work was kept.
   procedure Exchange_With_Login
     (Address, Path : String; Download : Boolean; Reply : out Exchange; Need : out Login_Need;
      Kept : out Remembering)
   is
      use type Hostkit.Secrets.Outcome;
      Fetcher : Fetch_Access;
      Saver : Save_Access;
      Keeper : Keep_Access;
      Finder : Find_Access;
      Dropper : Drop_Access;
      Server : constant String := OPDS.Origin (Address);
      Secure : constant Boolean := Starts (Server, "https://");
      Known : Login;
      Sent : Boolean := False;
      Digest_Sent : Boolean := False;

      procedure Send (Authorization : String) is
      begin
         if Download then
            Saver (Address, Authorization, Path, Reply);
         else
            Fetcher (Address, Authorization, Reply);
         end if;
      end Send;

      function Digest_Value return String is
         Count : Positive;
         Nonce, Value : Unbounded_String;
      begin
         Logins.Next_Count (Server, Count);
         if Http_Client.Auth.Digest.Generate_CNonce (Nonce) /= Http_Client.Errors.Ok
           or else Http_Client.Auth.Digest.Generate_Response
             (Known.Digest, To_String (Known.User), To_String (Known.Password), "GET", OPDS.Target (Address), Count,
              To_String (Nonce), Value, Allow_Legacy_MD5 => True) /= Http_Client.Errors.Ok
         then
            return "";
         end if;
         return To_String (Value);
      end Digest_Value;

      function Has_Login return Boolean is (Length (Known.User) > 0);
   begin
      Need := (others => <>);
      Kept := Not_Asked;
      Mailbox.Get_Network (Fetcher, Saver);
      Logins.Get_Keyring (Keeper, Finder, Dropper);
      Logins.Get (Server, Known);
      --  A login kept by an earlier Books, asked for once.
      if Server /= "" and then not Known.Looked_Up then
         declare
            Secret : Unbounded_String;
            Result : Hostkit.Secrets.Outcome;
            Break : Natural;
         begin
            Finder (Server, Secret, Result);
            Break := Index (Secret, "" & ASCII.LF);
            if Result = Hostkit.Secrets.Done and then Break > 1 then
               Known.User := Unbounded_Slice (Secret, 1, Break - 1);
               Known.Password := Unbounded_Slice (Secret, Break + 1, Length (Secret));
            end if;
            Known.Looked_Up := True;
            Logins.Put (Known);
         end;
      end if;
      for Attempt in 1 .. 3 loop
         if Has_Login and then Known.Has_Digest then
            Sent := True;
            Digest_Sent := True;
            Send (Digest_Value);
         elsif Has_Login and then Secure then
            Sent := True;
            Send (Http_Client.Auth.Basic_Authorization_Value (To_String (Known.User), To_String (Known.Password)));
         else
            Send ("");
         end if;
         exit when Reply.Status /= 401;
         declare
            Lines : constant String := To_String (Reply.Challenges);
            First : Positive := Lines'First;
            Digest : Http_Client.Auth.Digest.Challenge;
            Has_Digest, Has_Basic : Boolean := False;
            Form : OPDS.Login_Form;
         begin
            for I in Lines'Range loop
               if Lines (I) = ASCII.LF then
                  declare
                     Line : constant String := Ada.Strings.Fixed.Trim (Lines (First .. I - 1), Ada.Strings.Both);
                     Parsed : Http_Client.Auth.Digest.Challenge;
                  begin
                     if Starts (Line, "digest ") and then not Has_Digest
                       and then Http_Client.Auth.Digest.Parse_Challenge (Line, Parsed) = Http_Client.Errors.Ok
                       and then Parsed.Valid
                     then
                        Digest := Parsed;
                        Has_Digest := True;
                        Need.Realm := Parsed.Realm;
                     elsif Starts (Line, "basic") then
                        Has_Basic := True;
                        if Length (Need.Realm) = 0 then
                           Need.Realm := To_Unbounded_String (Realm_Of (Line));
                        end if;
                     end if;
                  end;
                  First := I + 1;
               end if;
            end loop;
            if OPDS.Is_Authentication (To_String (Reply.Media))
              and then OPDS.Read_Authentication (To_String (Reply.Text), Form)
            then
               Has_Basic := Has_Basic or else Form.Basic;
               if Length (Form.Title) > 0 then
                  Need.Realm := Form.Title;
               end if;
               Need.User_Label := Form.User_Label;
               Need.Password_Label := Form.Password_Label;
            end if;
            Need.Origin := To_Unbounded_String (Server);
            Need.Tried := Sent;
            Need.Insecure := Has_Basic and then not Has_Digest and then not Secure;
            --  Asked again: with Digest where it is new or its nonce went
            --  stale, or with Basic over https not yet sent.
            if Has_Login and then Has_Digest and then (not Digest_Sent or else Digest.Stale) then
               Known.Digest := Digest;
               Known.Has_Digest := True;
               Known.Count := 0;
               Logins.Put (Known);
            elsif Has_Login and then Has_Basic and then Secure and then not Sent then
               null;
            else
               if Sent then
                  --  Refused: not sent again, nor its kept copy read again.
                  Known.User := Null_Unbounded_String;
                  Known.Password := Null_Unbounded_String;
                  Known.Has_Digest := False;
                  Known.Fresh := False;
                  Logins.Put (Known);
               end if;
               Reply.Result := Needs_Login;
               return;
            end if;
         end;
      end loop;
      if Reply.Status = 401 then
         Reply.Result := Needs_Login;
      elsif Reply.Result = Done and then Sent and then Known.Fresh then
         Kept := (if Keeper (Server, To_String (Known.User) & ASCII.LF & To_String (Known.Password))
                    = Hostkit.Secrets.Done then Remembered else Not_Remembered);
         --  As stored now: its Digest nonce count has moved on.
         Logins.Get (Server, Known);
         Known.Fresh := False;
         Logins.Put (Known);
      end if;
   end Exchange_With_Login;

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
      Result : Answer := (Kind => Item.Kind, Address => Item.Address, others => <>);
      --  Address fetched, a login sent where its server asks for one.
      procedure Get (Address : String; Text, Final : out Unbounded_String) is
         Reply : Exchange;
         Kept : Remembering;
      begin
         Exchange_With_Login (Address, "", False, Reply, Result.Login, Kept);
         if Kept /= Not_Asked then
            Result.Remembered := Kept;
         end if;
         Text := Reply.Text;
         Final := Reply.Final;
         Result.HTTP_Status := Reply.Status;
         Result.Result := Reply.Result;
      end Get;
      procedure Page (Address : String) is
         Text, Final : Unbounded_String;
      begin
         Get (Address, Text, Final);
         Result.Address := Final;
         if Result.Result = Done and then not OPDS.Read (To_String (Text), To_String (Final), Result.Feed) then
            Result.Result := Not_A_Catalog;
         end if;
      end Page;
   begin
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
                     Get (To_String (Item.Description), Text, Final);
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
               Reply : Exchange;
               Kept : Remembering;
            begin
               if Path = "" then
                  Result.Result := Write_Failed;
               else
                  Exchange_With_Login (To_String (Item.Address), Path, True, Reply, Result.Login, Kept);
                  Result.Remembered := Kept;
                  Result.HTTP_Status := Reply.Status;
                  Result.Result := Reply.Result;
                  Result.Path := To_Unbounded_String (Path);
               end if;
            end;
      end case;
      if Result.Result = Needs_Login then
         Mailbox.Park (Item);
      end if;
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

   procedure Log_In (By : Owner; Origin, User, Password : String) is
      Known : Login;
      Item : Job;
      Got : Boolean;
   begin
      if Origin = "" or else not Valid_Login (User, Password) then
         return;
      end if;
      Logins.Get (Origin, Known);
      Known.User := To_Unbounded_String (User);
      Known.Password := To_Unbounded_String (Password);
      Known.Fresh := True;
      Known.Looked_Up := True;
      Logins.Put (Known);
      Mailbox.Unpark (By, Item, Got);
      if Got then
         Put (Item);
      end if;
   end Log_In;

   function Known_User (Origin : String) return String is
      Known : Login;
   begin
      Logins.Get (Origin, Known);
      return To_String (Known.User);
   end Known_User;

   --  A kept login removed on a task of its own: the keyring may first ask
   --  the user to unlock it.
   task type Forgetter is
      entry Start (Origin : String; Drop : Drop_Access);
   end Forgetter;
   type Forgetter_Access is access Forgetter;
   procedure Free is new Ada.Unchecked_Deallocation (Forgetter, Forgetter_Access);
   Last_Forgetter : Forgetter_Access;

   task body Forgetter is
      Server : Unbounded_String;
      Dropper : Drop_Access;
      Result : Hostkit.Secrets.Outcome;
      pragma Unreferenced (Result);
   begin
      accept Start (Origin : String; Drop : Drop_Access) do
         Server := To_Unbounded_String (Origin);
         Dropper := Drop;
      end Start;
      Result := Dropper (To_String (Server));
   exception
      when others =>
         null;
   end Forgetter;

   procedure Forget_Login (Origin : String) is
      Known : Login;
      Keeper : Keep_Access;
      Finder : Find_Access;
      Dropper : Drop_Access;
   begin
      if Origin = "" then
         return;
      end if;
      Logins.Get (Origin, Known);
      Known := (Origin => Known.Origin, Looked_Up => True, others => <>);
      Logins.Put (Known);
      Logins.Get_Keyring (Keeper, Finder, Dropper);
      if Last_Forgetter /= null and then Last_Forgetter'Terminated then
         Free (Last_Forgetter);
      end if;
      Last_Forgetter := new Forgetter;
      Last_Forgetter.Start (Origin, Dropper);
   end Forget_Login;

   procedure Use_Keyring (Keep : Keep_Access; Find : Find_Access; Drop : Drop_Access) is
   begin
      Logins.Set_Keyring (Keep, Find, Drop);
   end Use_Keyring;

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
