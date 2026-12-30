with Ada.Calendar;
with Ada.Environment_Variables;
with Ada.Streams;
with Ada.Unchecked_Deallocation;
with Books.Files;
with Hostkit.Descriptors;
with Hostkit.Fs;
with Hostkit.Spawn;
with Hostkit.Spawn.Supervision;
with Imagelib.Encoding;

package body Books.Printing is
   use Ada.Strings.Unbounded;
   use type Ada.Calendar.Time;
   use type Ada.Streams.Stream_Element_Offset;
   use type Hostkit.Host.Kind;
   use type Hostkit.Printing.Paper_Orientation;
   use type Hostkit.Descriptors.Transfer_Outcome;
   use type Hostkit.Spawn.Spawn_Outcome;
   use type Hostkit.Spawn.Wait_State;

   function U (Text : String) return Unbounded_String renames To_Unbounded_String;

   function Image (N : Natural) return String is
      Text : constant String := N'Image;
   begin
      return Text (Text'First + 1 .. Text'Last);
   end Image;

   procedure Page_Pixels (Job : Options; Width, Height : out Positive) is
      --  The paper in tenths of a millimetre.
      Short, Long : Positive;
   begin
      case Job.Paper is
         when Hostkit.Printing.Printer_Paper | Hostkit.Printing.A4 => Short := 2_100; Long := 2_970;
         when Hostkit.Printing.Letter => Short := 2_159; Long := 2_794;
         when Hostkit.Printing.Legal => Short := 2_159; Long := 3_556;
         when Hostkit.Printing.A3 => Short := 2_970; Long := 4_200;
         when Hostkit.Printing.A5 => Short := 1_480; Long := 2_100;
      end case;
      Short := (Short * Print_DPI + 127) / 254;
      Long := (Long * Print_DPI + 127) / 254;
      if Job.Orientation = Hostkit.Printing.Landscape then
         Width := Long;
         Height := Short;
      else
         Width := Short;
         Height := Long;
      end if;
   end Page_Pixels;

   function Media_Name (Paper : Hostkit.Printing.Paper_Size) return String is
     (case Paper is
         when Hostkit.Printing.Printer_Paper => "",
         when Hostkit.Printing.A4 => "A4",
         when Hostkit.Printing.Letter => "Letter",
         when Hostkit.Printing.Legal => "Legal",
         when Hostkit.Printing.A3 => "A3",
         when Hostkit.Printing.A5 => "A5");

   function Destinations (Output : String) return Hostkit.String_Vectors.Vector is
      Result : Hostkit.String_Vectors.Vector;
      First : Positive := Output'First;
      procedure Take (Last : Natural) is
         Line : String renames Output (First .. Last);
         Low : Positive := Line'First;
         High : Natural := Line'Last;
      begin
         while Low <= High and then Line (Low) in ' ' | ASCII.HT loop
            Low := Low + 1;
         end loop;
         while High >= Low and then Line (High) in ' ' | ASCII.HT | ASCII.CR loop
            High := High - 1;
         end loop;
         if Low <= High and then not Result.Contains (U (Line (Low .. High))) then
            Result.Append (U (Line (Low .. High)));
         end if;
      end Take;
   begin
      for I in Output'Range loop
         if Output (I) = ASCII.LF then
            Take (I - 1);
            First := I + 1;
         end if;
      end loop;
      if First <= Output'Last then
         Take (Output'Last);
      end if;
      return Result;
   end Destinations;

   function Default_Of (Output : String) return String is
      Marker : constant String := "system default destination: ";
   begin
      for L of Destinations (Output) loop
         declare
            Line : constant String := To_String (L);
         begin
            if Line'Length > Marker'Length and then Line (Line'First .. Line'First + Marker'Length - 1) = Marker then
               return Line (Line'First + Marker'Length .. Line'Last);
            end if;
         end;
      end loop;
      return "";
   end Default_Of;

   function Run
     (Program : String; Arguments : Hostkit.String_Vectors.Vector; Output : out Unbounded_String) return Boolean
   is
      Ends : Hostkit.Descriptors.Pipe_Ends;
      With_Options : Hostkit.Spawn.Options;
      Child : Hostkit.Spawn.Process_Handle;
      Status : Hostkit.Spawn.Status;
      Deadline : constant Ada.Calendar.Time := Ada.Calendar.Clock + Duration (Most_Seconds);
      Buffer : Ada.Streams.Stream_Element_Array (1 .. 4_096);
      Last : Ada.Streams.Stream_Element_Offset;
      Ended : Boolean := False;
      procedure Keep (Name, Value : String) is
      begin
         if Name not in "LC_ALL" | "LANG" | "LANGUAGE" | "LC_MESSAGES" then
            With_Options.Environment.Append (U (Name & "=" & Value));
         end if;
      end Keep;
   begin
      Output := Null_Unbounded_String;
      if not Hostkit.Descriptors.Create_Pipe (Ends) then
         return False;
      elsif not Hostkit.Descriptors.Set_Inheritable (Ends.Write_End, True) then
         Hostkit.Descriptors.Close (Ends.Read_End);
         Hostkit.Descriptors.Close (Ends.Write_End);
         return False;
      end if;
      --  The C locale, so lpstat's words are the ones Default_Of reads.
      With_Options.Replace_Environment := True;
      Ada.Environment_Variables.Iterate (Keep'Access);
      With_Options.Environment.Append (U ("LC_ALL=C"));
      With_Options.Output := Ends.Write_End;
      With_Options.Error_Output := Ends.Write_End;
      if Hostkit.Spawn.Start (Program, Arguments, With_Options, Child) /= Hostkit.Spawn.Spawn_Ok then
         Hostkit.Descriptors.Close (Ends.Read_End);
         Hostkit.Descriptors.Close (Ends.Write_End);
         return False;
      end if;
      Hostkit.Descriptors.Close (Ends.Write_End);
      while not Ended and then Ada.Calendar.Clock < Deadline loop
         if Hostkit.Descriptors.Wait_Readable (Ends.Read_End, 500) then
            if Hostkit.Descriptors.Read (Ends.Read_End, Buffer, Last) = Hostkit.Descriptors.Transfer_Ok then
               for B of Buffer (Buffer'First .. Last) loop
                  if Length (Output) < Most_Output then
                     Append (Output, Character'Val (B));
                  end if;
               end loop;
            else
               Ended := True;
            end if;
         end if;
      end loop;
      Hostkit.Descriptors.Close (Ends.Read_End);
      if not Ended then
         --  A spooler that hangs, such as one waiting for a server that does not answer.
         Ended := Hostkit.Spawn.Supervision.Stop_Now (Child);
      end if;
      Ended := Hostkit.Spawn.Wait (Child, Hostkit.Spawn.Wait_Block, Status);
      Hostkit.Spawn.Release (Child);
      return Ended and then Status.State = Hostkit.Spawn.Wait_Exited and then Status.Exit_Code = 0;
   end Run;

   procedure Find_Printers (Names : out Hostkit.String_Vectors.Vector; Default : out Unbounded_String) is
      Output : Unbounded_String;
      Arguments : Hostkit.String_Vectors.Vector;
   begin
      Names.Clear;
      Default := Null_Unbounded_String;
      case Hostkit.Host.Current is
         when Hostkit.Host.Windows =>
            Names := Hostkit.Printing.Printers;
            Default := U (Hostkit.Printing.Default_Printer);
         when Hostkit.Host.Linux | Hostkit.Host.MacOS =>
            Arguments.Append (U ("-e"));
            if Run (To_String (Lister), Arguments, Output) then
               Names := Destinations (To_String (Output));
            end if;
            Arguments.Replace_Element (1, U ("-d"));
            if Run (To_String (Lister), Arguments, Output) then
               Default := U (Default_Of (To_String (Output)));
            end if;
         when Hostkit.Host.Unsupported => null;
      end case;
   end Find_Printers;

   function Arguments
     (Job : Options; Title : String; Files : Hostkit.String_Vectors.Vector) return Hostkit.String_Vectors.Vector
   is
      Result : Hostkit.String_Vectors.Vector;
      procedure Add (Text : String) is
      begin
         Result.Append (U (Text));
      end Add;
   begin
      if Length (Job.Printer) > 0 then
         Add ("-d");
         Add (To_String (Job.Printer));
      end if;
      Add ("-n");
      Add (Image (Job.Copies));
      Add ("-o");
      Add (if Job.Two_Sided then "sides=two-sided-long-edge" else "sides=one-sided");
      if Media_Name (Job.Paper) /= "" then
         Add ("-o");
         Add ("media=" & Media_Name (Job.Paper));
      end if;
      if Job.Orientation /= Hostkit.Printing.Printer_Orientation then
         Add ("-o");
         Add (if Job.Orientation = Hostkit.Printing.Landscape then "orientation-requested=4"
              else "orientation-requested=3");
      end if;
      Add ("-o");
      Add ("fit-to-page");
      if Title'Length > 0 then
         Add ("-t");
         Add (Title);
      end if;
      for F of Files loop
         --  A file named like an option is still a file.
         Add ((if Length (F) > 0 and then Element (F, 1) = '-' then "./" else "") & To_String (F));
      end loop;
      return Result;
   end Arguments;

   function Settings_Of (Job : Options) return Hostkit.Printing.Job_Settings is
     ((Copies => Job.Copies,
       Sides => (if Job.Two_Sided then Hostkit.Printing.Long_Edge else Hostkit.Printing.One_Sided),
       Paper => Job.Paper,
       Orientation => (if Job.Orientation = Hostkit.Printing.Landscape then Hostkit.Printing.Landscape
                       else Hostkit.Printing.Portrait)));

   --  Stack of the task that encodes a PNG: the compressor copies its whole
   --  input onto the stack, four bytes a pixel, so a page of A3 at
   --  Print_DPI needs a few times its 31 MB.
   Encoder_Stack : constant := 512 * 1_024 * 1_024;

   type Byte_Access is access Imagelib.Byte_Array;
   procedure Free is new Ada.Unchecked_Deallocation (Imagelib.Byte_Array, Byte_Access);
   type Text_Access is access String;
   procedure Free is new Ada.Unchecked_Deallocation (String, Text_Access);
   type Pixel_Access is access Ada.Streams.Stream_Element_Array;
   procedure Free is new Ada.Unchecked_Deallocation (Ada.Streams.Stream_Element_Array, Pixel_Access);

   --  Picture as PNG, encoded in a task with room for the compressor; null
   --  when it fails.
   procedure Encode (Picture : Imagelib.Image; Data : out Byte_Access) is
   begin
      Data := null;
      declare
         task Encoder with Storage_Size => Encoder_Stack;
         task body Encoder is
         begin
            Data := new Imagelib.Byte_Array'(Imagelib.Encoding.To_PNG (Picture));
         exception
            when others =>  --  AQ: audited exception boundary. A failed encoding is no page, and the job fails.
               Data := null;
         end Encoder;
      begin
         null;
      end;
   end Encode;

   --  Delete the job's folder and the pictures in it.
   procedure Clean (Item : in out Spool) is
      Unused : Hostkit.Fs.Delete_Tree_Outcome;
   begin
      if Length (Item.Folder) > 0 then
         Unused := Hostkit.Fs.Delete_Tree_No_Follow (To_String (Item.Folder));
      end if;
      Item.Folder := Null_Unbounded_String;
      Item.Files.Clear;
      Item.Open := False;
   end Clean;

   function Start
     (Item : in out Spool; Job : Options; Title : String; Host : Hostkit.Host.Kind := Hostkit.Host.Current)
      return Boolean
   is
   begin
      Cancel (Item);
      Item.Host := Host;
      Item.Job := Job;
      Item.Title := To_Unbounded_String (Title);
      Item.Count := 0;
      if Host = Hostkit.Host.Windows then
         Item.Open := Hostkit.Printing.Start
           ((if Length (Job.Printer) > 0 then To_String (Job.Printer) else Hostkit.Printing.Default_Printer),
            Title, Settings_Of (Job), Item.Windows_Job);
      elsif Host in Hostkit.Host.Linux | Hostkit.Host.MacOS then
         Item.Folder := To_Unbounded_String (Hostkit.Fs.Create_Temporary_Directory ("books-print"));
         Item.Open := Length (Item.Folder) > 0;
      end if;
      return Item.Open;
   end Start;

   function Put (Item : in out Spool; Picture : Imagelib.Image) return Boolean is
   begin
      if not Item.Open or else Picture.Width = 0 or else Picture.Height = 0 or else Item.Count >= Most_Pages then
         return False;
      elsif Item.Host = Hostkit.Host.Windows then
         declare
            Size : constant Ada.Streams.Stream_Element_Offset :=
              Ada.Streams.Stream_Element_Offset (Picture.Pixels.Length);
            Pixels : Pixel_Access := new Ada.Streams.Stream_Element_Array (1 .. Size);
            Spooled : Boolean;
         begin
            for I in Pixels'Range loop
               Pixels (I) := Picture.Pixels (Natural (I - 1));
            end loop;
            Spooled := Hostkit.Printing.Put_Page (Item.Windows_Job, Picture.Width, Picture.Height, Pixels.all);
            Free (Pixels);
            Item.Count := Item.Count + (if Spooled then 1 else 0);
            return Spooled;
         end;
      end if;
      declare
         Data : Byte_Access;
         Text : Text_Access;
         --  Numbered so that lp takes them in order.
         Number : constant String := Image (Item.Count + 10_001);
         Path : constant String := To_String (Item.Folder) & "/page-" & Number (Number'First + 1 .. Number'Last)
           & ".png";
         Written : Boolean;
      begin
         Encode (Picture, Data);
         if Data = null then
            return False;
         end if;
         Text := new String (1 .. Data'Length);
         for I in Text'Range loop
            Text (I) := Character'Val (Data (Data'First + Ada.Streams.Stream_Element_Offset (I - 1)));
         end loop;
         Free (Data);
         Written := Books.Files.Write (Path, Text.all);
         Free (Text);
         if Written then
            Item.Files.Append (U (Path));
            Item.Count := Item.Count + 1;
         end if;
         return Written;
      end;
   end Put;

   function Pages (Item : Spool) return Natural is (Item.Count);

   function Finish (Item : in out Spool) return Boolean is
      Taken : Boolean := False;
      Output : Unbounded_String;
   begin
      if not Item.Open then
         return False;
      elsif Item.Host = Hostkit.Host.Windows then
         Item.Open := False;
         if Item.Count = 0 then
            Hostkit.Printing.Cancel (Item.Windows_Job);
            return False;
         end if;
         return Hostkit.Printing.Finish (Item.Windows_Job);
      end if;
      if Item.Count > 0 then
         Taken := Run (To_String (Spooler), Arguments (Item.Job, To_String (Item.Title), Item.Files), Output);
      end if;
      Clean (Item);
      return Taken;
   end Finish;

   procedure Cancel (Item : in out Spool) is
   begin
      if Item.Open and then Item.Host = Hostkit.Host.Windows then
         Hostkit.Printing.Cancel (Item.Windows_Job);
         Item.Open := False;
      end if;
      Clean (Item);
   end Cancel;
end Books.Printing;
