with Ada.Unchecked_Deallocation;

package body Books.Lookups is
   use Ada.Strings.Unbounded;

   type Job is record
      Serial : Natural := 0;
      Word, Language : Unbounded_String;
      From : Source := Local;
   end record;

   protected Mailbox is
      procedure Put (Item : Job; Start : out Boolean);
      --  The next job, or Got False, and then the worker ends.
      procedure Next (Item : out Job; Got : out Boolean);
      procedure Give (Serial : Natural; Result : Answer);
      procedure Take (Result : out Answer; Got : out Boolean);
      procedure Set_Folders (Folders : Dictionaries.Folder_Lists.Vector);
      procedure Get_Folders (Folders : out Dictionaries.Folder_Lists.Vector; Changed : out Boolean);
      function Busy return Boolean;
   private
      Waiting : Job;
      Has_Job, Running, Ready : Boolean := False;
      Serial : Natural := 0;
      Latest : Answer;
      Places : Dictionaries.Folder_Lists.Vector := Dictionaries.Default_Folders;
      New_Places : Boolean := True;
   end Mailbox;

   protected body Mailbox is
      procedure Put (Item : Job; Start : out Boolean) is
      begin
         Serial := Serial + 1;
         Waiting := Item;
         Waiting.Serial := Serial;
         Has_Job := True;
         Ready := False;
         Start := not Running;
         Running := True;
      end Put;

      procedure Next (Item : out Job; Got : out Boolean) is
      begin
         Got := Has_Job;
         Item := Waiting;
         Has_Job := False;
         Running := Got;
      end Next;

      procedure Give (Serial : Natural; Result : Answer) is
      begin
         if Serial = Mailbox.Serial then
            Latest := Result;
            Ready := True;
         end if;
      end Give;

      procedure Take (Result : out Answer; Got : out Boolean) is
      begin
         Got := Ready;
         Result := Latest;
         Ready := False;
      end Take;

      procedure Set_Folders (Folders : Dictionaries.Folder_Lists.Vector) is
      begin
         Places := Folders;
         New_Places := True;
      end Set_Folders;

      procedure Get_Folders (Folders : out Dictionaries.Folder_Lists.Vector; Changed : out Boolean) is
      begin
         Folders := Places;
         Changed := New_Places;
         New_Places := False;
      end Get_Folders;

      function Busy return Boolean is (Running or else Has_Job);
   end Mailbox;

   --  Touched only by the one worker running.
   Shelf : Dictionaries.Shelf;
   Scanned : Boolean := False;
   Scanned_As : Unbounded_String;

   procedure Run (Item : Job) is
      Result : Answer := (Word => Item.Word, others => <>);
      Folders : Dictionaries.Folder_Lists.Vector;
      Changed : Boolean;
   begin
      case Item.From is
         when Local =>
            Mailbox.Get_Folders (Folders, Changed);
            --  Scanned again when the folders, or a dictionary in them,
            --  changed since.
            declare
               Now : constant String := Dictionaries.Signature (Folders);
            begin
               if Changed or else not Scanned or else Now /= To_String (Scanned_As) then
                  Dictionaries.Scan (Shelf, Folders);
                  Scanned := True;
                  Scanned_As := To_Unbounded_String (Now);
               end if;
            end;
            Result.Dictionaries := Dictionaries.Count (Shelf);
            Result.Text := To_Unbounded_String (Dictionaries.Look_Up (Shelf, To_String (Item.Word)));
            Result.Status := (if Length (Result.Text) > 0 then Found_Local else Missing_Local);
         when Web =>
            declare
               Got : Online.Outcome;
            begin
               Online.Look_Up (To_String (Item.Word), To_String (Item.Language), Result.Text, Result.Site, Got);
               Result.Status := (case Got is when Online.Found => Found_Web, when Online.Missing => Missing_Web,
                                 when Online.Failed => Failed_Web);
            end;
      end case;
      Mailbox.Give (Item.Serial, Result);
   exception
      when others =>
         Mailbox.Give (Item.Serial, (Word => Item.Word,
                                     Status => (if Item.From = Local then Missing_Local else Failed_Web),
                                     others => <>));
   end Run;

   --  Lists are read in blocks and entries one at a time, as values on the
   --  stacks: room for several of the largest.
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
         Run (Item);
      end loop;
   end Worker;

   procedure Use_Folders (Folders : Books.Dictionaries.Folder_Lists.Vector) is
   begin
      Mailbox.Set_Folders (Folders);
   end Use_Folders;

   procedure Ask (Word, Language : String; From : Source) is
      Start : Boolean;
   begin
      Mailbox.Put ((Serial => 0, Word => To_Unbounded_String (Word), Language => To_Unbounded_String (Language),
                    From => From), Start);
      if Start then
         if Last_Worker /= null and then Last_Worker'Terminated then
            Free (Last_Worker);
         end if;
         Last_Worker := new Worker;
      end if;
   end Ask;

   function Take (Result : out Answer) return Boolean is
      Got : Boolean;
   begin
      Mailbox.Take (Result, Got);
      return Got;
   end Take;

   function Busy return Boolean is (Mailbox.Busy);
end Books.Lookups;
