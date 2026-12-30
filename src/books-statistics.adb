with Ada.Calendar.Formatting;
with Ada.Calendar.Time_Zones;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Hostkit.Fs;
with Jsonlib.Documents; use Jsonlib.Documents;
with Jsonlib.Errors;
with Jsonlib.Parsers;
with Jsonlib.Serializers;

package body Books.Statistics is
   use type Ada.Calendar.Time;
   Maximum : constant := 1_048_576;
   Epoch : constant Ada.Calendar.Time := Ada.Calendar.Formatting.Time_Of (1970, 1, 1, 0.0, Time_Zone => 0);
   Bad : exception;

   --  The UTC midnight starting day Y-M-D.
   function Midnight (Y : Ada.Calendar.Year_Number; M : Ada.Calendar.Month_Number; D : Ada.Calendar.Day_Number)
                      return Day is
     (Day (Long_Long_Integer (Ada.Calendar.Formatting.Time_Of (Y, M, D, 0.0, Time_Zone => 0) - Epoch) / 86_400));

   function Day_Of (Moment : Ada.Calendar.Time) return Day is
      Offset : constant Ada.Calendar.Time_Zones.Time_Offset := Ada.Calendar.Time_Zones.UTC_Time_Offset (Moment);
   begin
      return Midnight (Ada.Calendar.Formatting.Year (Moment, Offset), Ada.Calendar.Formatting.Month (Moment, Offset),
                       Ada.Calendar.Formatting.Day (Moment, Offset));
   end Day_Of;

   procedure Split (Of_Day : Day; Y : out Ada.Calendar.Year_Number; M : out Ada.Calendar.Month_Number;
                    D : out Ada.Calendar.Day_Number) is
      Moment : constant Ada.Calendar.Time := Epoch + Duration (Of_Day) * 86_400.0;
   begin
      Y := Ada.Calendar.Formatting.Year (Moment, 0);
      M := Ada.Calendar.Formatting.Month (Moment, 0);
      D := Ada.Calendar.Formatting.Day (Moment, 0);
   end Split;

   function Year_Start (Today : Day) return Day is
      Y : Ada.Calendar.Year_Number;
      M : Ada.Calendar.Month_Number;
      D : Ada.Calendar.Day_Number;
   begin
      Split (Today, Y, M, D);
      return Midnight (Y, 1, 1);
   end Year_Start;

   function Image (Of_Day : Day) return String is
      Y : Ada.Calendar.Year_Number;
      M : Ada.Calendar.Month_Number;
      D : Ada.Calendar.Day_Number;
      function Two (N : Natural) return String is
        ([Character'Val (Character'Pos ('0') + N / 10), Character'Val (Character'Pos ('0') + N mod 10)]);
   begin
      Split (Of_Day, Y, M, D);
      return Two (Y / 100) & Two (Y mod 100) & "-" & Two (M) & "-" & Two (D);
   end Image;

   --  A day written as Image writes it.
   function Value (Text : String) return Day is
      function Digits_Of (S : String) return Natural is
         N : Natural := 0;
      begin
         for C of S loop
            if C not in '0' .. '9' then
               raise Bad;
            end if;
            N := N * 10 + (Character'Pos (C) - Character'Pos ('0'));
         end loop;
         return N;
      end Digits_Of;
   begin
      if Text'Length /= 10 or else Text (Text'First + 4) /= '-' or else Text (Text'First + 7) /= '-' then
         raise Bad;
      end if;
      declare
         Y : constant Natural := Digits_Of (Text (Text'First .. Text'First + 3));
         M : constant Natural := Digits_Of (Text (Text'First + 5 .. Text'First + 6));
         D : constant Natural := Digits_Of (Text (Text'First + 8 .. Text'First + 9));
      begin
         --  A date out of range fails Midnight's parameters or Day.
         return Midnight (Y, M, D);
      exception
         when Ada.Calendar.Time_Error => raise Bad;
      end;
   end Value;

   function Counted (Gap : Duration) return Natural is
     (if Gap <= 0.0 or else Gap > Max_Gap then 0 else Natural (Float'Floor (Float (Gap))));

   --  Keep the latest Keep_Days days and the Max_Books books read last.
   procedure Trim (L : in out Log) is
   begin
      while not L.Days.Is_Empty and then L.Days.Last_Key - L.Days.First_Key >= Keep_Days loop
         L.Days.Delete_First;
      end loop;
      while Natural (L.Books.Length) > Max_Books loop
         declare
            Oldest : Book_Maps.Cursor := L.Books.First;
            C : Book_Maps.Cursor := L.Books.First;
         begin
            while Book_Maps.Has_Element (C) loop
               if Book_Maps.Element (C).Last < Book_Maps.Element (Oldest).Last then
                  Oldest := C;
               end if;
               Book_Maps.Next (C);
            end loop;
            L.Books.Delete (Oldest);
         end;
      end loop;
   end Trim;

   procedure Add (L : in out Log; Book : String; On : Day; Seconds : Natural) is
      Item : Book_Record := (if L.Books.Contains (Book) then L.Books (Book) else (others => <>));
      Was : constant Natural := (if L.Days.Contains (On) then L.Days (On) else 0);
      Step : constant Natural := Natural'Min (Seconds, Max_Seconds - Natural'Min (Was, Max_Seconds));
   begin
      if Step = 0 then
         return;
      end if;
      L.Days.Include (On, Was + Step);
      Item.Seconds := (if Item.Seconds > Natural'Last - Step then Natural'Last else Item.Seconds + Step);
      Item.Last := Day'Max (Item.Last, On);
      L.Books.Include (Book, Item);
      L.Dirty := True;
      Trim (L);
   end Add;

   procedure Finish (L : in out Log; Book : String; On : Day) is
      Item : Book_Record := (if L.Books.Contains (Book) then L.Books (Book) else (others => <>));
   begin
      if Item.Finished = No_Day then
         Item.Finished := On;
         Item.Last := Day'Max (Item.Last, On);
         L.Books.Include (Book, Item);
         L.Dirty := True;
         Trim (L);
      end if;
   end Finish;

   function Between (L : Log; From, To : Day) return Natural is
      Sum : Natural := 0;
      C : Day_Maps.Cursor := L.Days.Ceiling (From);
   begin
      while Day_Maps.Has_Element (C) and then Day_Maps.Key (C) <= To loop
         Sum := Sum + Day_Maps.Element (C);
         Day_Maps.Next (C);
      end loop;
      return Sum;
   end Between;

   function Total (L : Log) return Natural is
     (if L.Days.Is_Empty then 0 else Between (L, L.Days.First_Key, L.Days.Last_Key));

   function Streak (L : Log; Today : Day) return Natural is
      Count : Natural := 0;
      D : Day := (if L.Days.Contains (Today) then Today else Today - 1);
   begin
      while L.Days.Contains (D) loop
         Count := Count + 1;
         D := D - 1;
      end loop;
      return Count;
   end Streak;

   function Finished_Between (L : Log; From, To : Day) return Natural is
      Count : Natural := 0;
   begin
      for B of L.Books loop
         if B.Finished /= No_Day and then B.Finished in From .. To then
            Count := Count + 1;
         end if;
      end loop;
      return Count;
   end Finished_Between;

   function Book (L : Log; Key : String) return Book_Record is
     (if L.Books.Contains (Key) then L.Books (Key) else (others => <>));

   procedure Stop (T : in out Tracker; L : in out Log; Now : Ada.Calendar.Time) is
   begin
      if Length (T.Key) > 0 then
         Add (L, To_String (T.Key), Day_Of (Now), Counted (Now - T.Since));
      end if;
      T.Key := Null_Unbounded_String;
      T.Since := Now;
   end Stop;

   procedure Close (T : in out Tracker; L : in out Log; Key : String; Now : Ada.Calendar.Time) is
   begin
      if Key /= "" and then To_String (T.Key) = Key then
         Stop (T, L, Now);
      end if;
   end Close;

   procedure Note (T : in out Tracker; L : in out Log; Key : String; Chapter, Page, Scroll : Natural;
                   Now : Ada.Calendar.Time; At_End : Boolean) is
      Today : constant Day := Day_Of (Now);
   begin
      if Key /= T.Key or else Chapter /= T.Chapter or else Page /= T.Page or else Scroll /= T.Scroll then
         --  The time since the last action counts for the book it was in.
         Stop (T, L, Now);
         T := (To_Unbounded_String (Key), Chapter, Page, Scroll, Now);
      end if;
      if At_End and then Book (L, Key).Seconds >= 60 then
         Finish (L, Key, Today);
      end if;
   end Note;

   function Encode (L : Log) return String is
      D : Document;
      Root : constant Node := D.New_Object;
      Days : constant Node := D.New_Array;
      Books : constant Node := D.New_Array;
   begin
      D.Set_Member (Root, "schema", D.New_Integer (1));
      for C in L.Days.Iterate loop
         declare
            Item : constant Node := D.New_Object;
         begin
            D.Set_Member (Item, "day", D.New_String (Image (Day_Maps.Key (C))));
            D.Set_Member (Item, "seconds", D.New_Integer (Long_Long_Integer (Day_Maps.Element (C))));
            D.Append (Days, Item);
         end;
      end loop;
      for C in L.Books.Iterate loop
         declare
            Item : constant Node := D.New_Object;
            B : constant Book_Record := Book_Maps.Element (C);
         begin
            D.Set_Member (Item, "sha256", D.New_String (Book_Maps.Key (C)));
            D.Set_Member (Item, "seconds", D.New_Integer (Long_Long_Integer (B.Seconds)));
            if B.Last /= No_Day then
               D.Set_Member (Item, "last", D.New_String (Image (B.Last)));
            end if;
            if B.Finished /= No_Day then
               D.Set_Member (Item, "finished", D.New_String (Image (B.Finished)));
            end if;
            D.Append (Books, Item);
         end;
      end loop;
      D.Set_Member (Root, "days", Days);
      D.Set_Member (Root, "books", Books);
      return Jsonlib.Serializers.To_String (D, Root);
   end Encode;

   function Decode (Data : String; L : out Log) return Boolean is
      D : Document;
      Error : Jsonlib.Errors.Error_Info;
      function Member (Obj : Node; Name : String; Kind : Value_Kind) return Node is
         N : constant Node := D.Member (Obj, Name);
      begin
         if not Is_Present (N) or else D.Kind (N) /= Kind then
            raise Bad;
         end if;
         return N;
      end Member;
      function Number (Obj : Node; Name : String) return Natural is
         V : constant Long_Long_Integer := D.As_Integer (Member (Obj, Name, Integer_Value));
      begin
         if V not in 0 .. Long_Long_Integer (Natural'Last) then
            raise Bad;
         end if;
         return Natural (V);
      end Number;
      function Text (Obj : Node; Name : String) return String is (D.As_String (Member (Obj, Name, String_Value)));
      function Optional_Day (Obj : Node; Name : String) return Day is
        (if Is_Present (D.Member (Obj, Name)) then Value (Text (Obj, Name)) else No_Day);
   begin
      L := (others => <>);
      Jsonlib.Parsers.Parse (Data, D, Error, (Max_Depth => 4, Max_Length => Maximum, others => <>));
      if Jsonlib.Errors.Failed (Error) or else D.Kind (D.Root) /= Object_Value
        or else Number (D.Root, "schema") /= 1
      then
         return False;
      end if;
      declare
         Days : constant Node := Member (D.Root, "days", Array_Value);
         Books : constant Node := Member (D.Root, "books", Array_Value);
      begin
         if D.Length (Days) > Keep_Days or else D.Length (Books) > Max_Books then
            raise Bad;
         end if;
         for I in 1 .. D.Length (Days) loop
            declare
               Item : constant Node := D.Element (Days, I);
               On : Day;
            begin
               if D.Kind (Item) /= Object_Value then
                  raise Bad;
               end if;
               On := Value (Text (Item, "day"));
               if Number (Item, "seconds") > Max_Seconds then
                  raise Bad;
               end if;
               L.Days.Insert (On, Number (Item, "seconds"));  --  A day twice fails here.
            end;
         end loop;
         for I in 1 .. D.Length (Books) loop
            declare
               Item : constant Node := D.Element (Books, I);
            begin
               if D.Kind (Item) /= Object_Value then
                  raise Bad;
               end if;
               declare
                  Key : constant String := Text (Item, "sha256");
               begin
                  if Key'Length /= 64 or else (for some C of Key => C not in '0' .. '9' | 'a' .. 'f') then
                     raise Bad;
                  end if;
                  --  A book twice fails here.
                  L.Books.Insert (Key, (Seconds => Number (Item, "seconds"),
                                        Finished => Optional_Day (Item, "finished"),
                                        Last => Optional_Day (Item, "last")));
               end;
            end;
         end loop;
      end;
      return True;
   exception
      when Bad | Constraint_Error =>
         L := (others => <>);
         return False;
   end Decode;

   function Load (Store : Files.Owner; L : out Log) return Boolean is
      Path : constant String := Files.Folder (Store) & "statistics.json";
   begin
      L := (others => <>);
      if Files.Folder (Store) = "" then
         return False;
      elsif Hostkit.Fs.Entry_Is_Absent (Path) and then Hostkit.Fs.Entry_Is_Absent (Path & ".bak") then
         return True;
      elsif not Hostkit.Fs.Entry_Is_Absent (Path) and then Decode (To_String (Files.Read (Path, Maximum)), L) then
         L.Kept := Files.Read (Path, Maximum);
         return True;
      elsif not Hostkit.Fs.Entry_Is_Absent (Path & ".bak")
        and then Decode (To_String (Files.Read (Path & ".bak", Maximum)), L)
      then
         --  The damaged file set aside, the backup taken in its place.
         if not Hostkit.Fs.Entry_Is_Absent (Path) then
            if not Hostkit.Fs.Move_No_Replace (Path, Path & ".broken-" & Files.Random_ID) then
               L := (others => <>);
               return False;
            end if;
         end if;
         L.Dirty := True;
         return True;
      end if;
      L := (others => <>);
      return False;
   exception
      when others =>
         L := (others => <>);
         return False;
   end Load;

   function Merge (Base, Mine, Theirs : Log) return Log is
      Result : Log := Theirs;
      function Sum (Was, Mine_Now, Base_Then : Natural; Most : Natural) return Natural is
        (if Mine_Now <= Base_Then then Was
         elsif Mine_Now - Base_Then > Most - Natural'Min (Was, Most) then Most
         else Was + (Mine_Now - Base_Then));
   begin
      for C in Mine.Days.Iterate loop
         declare
            On : constant Day := Day_Maps.Key (C);
            Then_Was : constant Natural := (if Base.Days.Contains (On) then Base.Days (On) else 0);
            There : constant Natural := (if Result.Days.Contains (On) then Result.Days (On) else 0);
         begin
            Result.Days.Include (On, Sum (There, Day_Maps.Element (C), Then_Was, Max_Seconds));
         end;
      end loop;
      for C in Mine.Books.Iterate loop
         declare
            Name : constant String := Book_Maps.Key (C);
            Here : constant Book_Record := Book_Maps.Element (C);
            Then_Was : constant Book_Record :=
              (if Base.Books.Contains (Name) then Base.Books (Name) else (others => <>));
            There : Book_Record := (if Result.Books.Contains (Name) then Result.Books (Name) else (others => <>));
         begin
            There.Seconds := Sum (There.Seconds, Here.Seconds, Then_Was.Seconds, Natural'Last);
            There.Last := Day'Max (There.Last, Here.Last);
            if Here.Finished /= No_Day and then (There.Finished = No_Day or else Here.Finished < There.Finished) then
               There.Finished := Here.Finished;
            end if;
            Result.Books.Include (Name, There);
         end;
      end loop;
      Trim (Result);
      Result.Dirty := Mine.Dirty;
      Result.Kept := Theirs.Kept;
      return Result;
   end Merge;

   function Save (Store : Files.Owner; L : in out Log) return Boolean is
      Path : constant String := Files.Folder (Store) & "statistics.json";
      Guard : Files.Hold;
   begin
      if not L.Dirty then
         return True;
      elsif Files.Folder (Store) = "" or else not Files.Lock (Files.Folder (Store), Guard) then
         return False;
      end if;
      if not Hostkit.Fs.Entry_Is_Absent (Path) then
         declare
            Before : constant String := To_String (Files.Read (Path, Maximum));
            Old, Base : Log;
         begin
            if Decode (Before, Old) then
               if Before /= To_String (L.Kept) then
                  --  Counted by another Books since this one read it: taken in.
                  if Length (L.Kept) = 0 or else not Decode (To_String (L.Kept), Base) then
                     Base := (others => <>);
                  end if;
                  L := Merge (Base, L, Old);
               end if;
               if not Files.Write (Path & ".bak", Before, True) then
                  return False;
               end if;
            end if;
         end;
      end if;
      declare
         Data : constant String := Encode (L);
      begin
         if Files.Write (Path, Data, True) then
            L.Dirty := False;
            L.Kept := To_Unbounded_String (Data);
            return True;
         end if;
         return False;
      end;
   exception
      when others => return False;
   end Save;
end Books.Statistics;
