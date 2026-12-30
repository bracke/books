with Ada.Directories;
with Ada.Calendar.Formatting;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Books.CFI;
with Books.XML;
with I18N.Segmentation;
with Books.Sentences;
with Books.Files;
with Books.Limits;
with Books.Pace;
with Books.URIs;
with Guikit.Utf8;
package body Books.Reader is
   use type Styles.Preferences;
   use Ada.Strings.Unbounded, Books.Errors;
   use type Types.Occurrence_ID, Types.Generation, Limits.Size;

   --  No chapter counted: those of another book or rendition are not these.
   procedure Forget_Words (S : in out Session) is
   begin
      S.Word_Counts.Clear;
      S.Words_Generation := S.Words_Generation + 1;
      S.Pace_Chapter := 0;
      S.Pace_Page := 0;
      S.Pace_Length := 0;
      S.Chapter_Left := 0;
      S.Page_Words := 0;
   end Forget_Words;
   function Here (S : Session) return Location is (S.Doc.Occurrence, Layout.First_Byte (S.Flow, S.Page));

   procedure Push (List : in out Trail.Vector; Value : Location) is
   begin
      if List.Last_Index = 256 then
         List.Delete_First;
      end if;
      List.Append (Value);
   end Push;

   function Timestamp return Unbounded_String is
     (To_Unbounded_String (Ada.Calendar.Formatting.Image (Ada.Calendar.Clock, Include_Time_Fraction => True)));

   function Mark_At_Page (S : Session) return Natural is
   begin
      for I in 1 .. S.Marks.Last_Index loop
         declare
            M : Annotation renames S.Marks (I);
         begin
            if M.Is_Bookmark and then M.Resolved and then M.First.Spine = S.Doc.Occurrence
              and then Layout.Page_At (S.Flow, M.First.Offset) = S.Page
            then
               return I;
            end if;
         end;
      end loop;
      return 0;
   end Mark_At_Page;

   function Covers (S : Session; M : Annotation; First, Limit : Natural) return Boolean is
     (M.Resolved and then not M.Is_Bookmark
      and then S.Doc.Occurrence in M.First.Spine .. M.Limit.Spine
      and then (M.First.Spine = M.Limit.Spine or else S.Pub.Spine (Positive (S.Doc.Occurrence)).Linear)
      and then (S.Doc.Occurrence /= M.First.Spine or else Limit > M.First.Offset)
      and then (S.Doc.Occurrence /= M.Limit.Spine or else First < M.Limit.Offset));

   procedure Resolve_Marks (S : in out Session) is
      --  A mark kept before anchors had their CFI gets it where it resolves.
      procedure Fill_CFI (A : in out Locations.Anchor) is
      begin
         if Length (A.Local_CFI) = 0 then
            A.Local_CFI := To_Unbounded_String (CFI.Local (S.Doc, A.Offset, A.Side));
         end if;
      end Fill_CFI;
   begin
      for M of S.Marks loop
         if M.First.Spine /= M.Limit.Spine then
            if M.First.Spine = S.Doc.Occurrence or else M.Limit.Spine = S.Doc.Occurrence then
               declare
                  Point : constant Locations.Anchor := (if M.First.Spine = S.Doc.Occurrence then M.First else M.Limit);
                  Offset : constant Integer := Locations.Resolve (S.Doc, Point);
               begin
                  if M.First.Spine = S.Doc.Occurrence then
                     M.First_Missed := Offset < 0;
                     if Offset >= 0 then
                        M.First.Offset := Offset;
                        Fill_CFI (M.First);
                     end if;
                  else
                     M.Limit_Missed := Offset < 0;
                     if Offset >= 0 then
                        M.Limit.Offset := Offset;
                        Fill_CFI (M.Limit);
                     end if;
                  end if;
                  M.Resolved := not (M.First_Missed or else M.Limit_Missed);
               end;
            end if;
         elsif M.First.Spine = S.Doc.Occurrence then
            declare
               A : constant Integer := Locations.Resolve (S.Doc, M.First);
               B : constant Integer := Locations.Resolve (S.Doc, M.Limit);
            begin
               M.Resolved := A >= 0 and then (if M.Is_Bookmark then B = A else B > A);
               if M.Resolved then
                  M.First.Offset := A;
                  M.Limit.Offset := B;
                  Fill_CFI (M.First);
                  Fill_CFI (M.Limit);
               end if;
            end;
         end if;
      end loop;
   end Resolve_Marks;

   procedure Annotate (S : in out Session; Note : String; Color : Tint; Is_Bookmark : Boolean := False) is
      M : Annotation;
   begin
      S.Notice := OK;
      if S.Marks.Last_Index + S.Aside.Last_Index >= 256 or else Note'Length > 4096
        or else not Guikit.Utf8.Is_Valid (Note)
      then
         S.Notice := Too_Large;
         return;
      elsif Is_Bookmark then
         M.First := Locations.Capture (S.Doc, Here (S).Offset);
         M.Limit := M.First;
      elsif S.Selection_End <= S.Selection_Start and then S.Completed.Is_Empty then
         S.Notice := No_Selection;
         return;
      else
         M.First := Locations.Capture (S.Doc, S.Selection_Start);
         M.Limit := Locations.Capture (S.Doc, S.Selection_End, Types.Before);
         if not S.Completed.Is_Empty then
            if S.Completed.First_Element.First.Spine < S.Doc.Occurrence then
               M.First := S.Completed.First_Element.First;
            else
               M.Limit := S.Completed.First_Element.Limit;
            end if;
         end if;
         declare
            Quote : constant String := Selected_Text (S);
            Last : Natural := Integer'Min (Quote'Last, 512);
         begin
            while Last < Quote'Last and then Character'Pos (Quote (Last + 1)) in 128 .. 191 loop
               Last := Last - 1;
            end loop;
            M.Quote := To_Unbounded_String (Quote (1 .. Last));
         end;
      end if;
      M.ID := To_Unbounded_String (Files.Random_ID);
      M.Created := Timestamp;
      M.Modified := M.Created;
      M.Note := To_Unbounded_String (Note);
      M.Color := Color;
      M.Is_Bookmark := Is_Bookmark;
      S.Marks.Append (M);
      S.Current_Mark := S.Marks.Last_Index;
   exception
      when Files.File_Error => S.Notice := Save_Error;
   end Annotate;

   procedure Edit (S : in out Session; Index : Positive; Note : String; Color : Tint) is
   begin
      if Index > S.Marks.Last_Index or else Note'Length > 4096 or else not Guikit.Utf8.Is_Valid (Note) then
         S.Notice := Save_Error;
         return;
      end if;
      S.Marks (Index).Note := To_Unbounded_String (Note);
      S.Marks (Index).Modified := Timestamp;
      S.Marks (Index).Color := Color;
      S.Notice := OK;
   end Edit;

   procedure Remove (S : in out Session; Index : Positive) is
   begin
      if Index <= S.Marks.Last_Index then
         S.Marks.Delete (Index);
         S.Current_Mark := 0;
      end if;
   end Remove;

   --  An element's place starts at the line break before its text: the
   --  offset of its text, past the breaks, so the page shown is the one its
   --  text starts on.
   function Past_Breaks (Visible : Unbounded_String; Offset : Natural) return Natural is
      Result : Natural := Offset;
   begin
      while Result < Length (Visible) and then Element (Visible, Result + 1) = ASCII.LF loop
         Result := Result + 1;
      end loop;
      return Result;
   end Past_Breaks;

   --  Stage replacements so a malformed link or chapter cannot discard the current page.
   procedure Move (Target : in out Layout.Flow; Source : in out Layout.Flow) is
   begin
      Target.Items.Move (Source.Items);
      Target.Rows.Move (Source.Rows);
      Target.Decorations.Move (Source.Decorations);
      Target.Pages := Source.Pages;
      Target.Reservation := Source.Reservation;
      Source := (others => <>);
   end Move;

   procedure Visit
     (S : in out Session; Font : in out Textrender.Renderer; At_Point : Location;
      Fragment : String := ""; Remember : Boolean := False; Reload : Boolean := False;
      Logical : Locations.Anchor := (others => <>))
   is
      Doc : Documents.Chapter;
      Flow : Layout.Flow;
      Before : constant Location := Here (S);
      Offset : Natural := At_Point.Offset;
      Changed : constant Boolean := Reload or else At_Point.Spine /= Before.Spine;
      Anchor : Natural;
   begin
      S.Notice := OK;
      if Changed then
         Documents.Load (S.Book, S.Pub, At_Point.Spine, S.Stop, Doc, S.Notice, S.Options, True,
                         Locked_Text => To_String (S.Locked_Text));
         if S.Notice /= OK then
            return;
         end if;
      end if;
      if Logical.Path /= "" then
         declare
            Resolved : constant Integer := (if Changed then Locations.Resolve (Doc, Logical)
                                            else Locations.Resolve (S.Doc, Logical));
         begin
            if Resolved < 0 then
               S.Notice := Invalid_URI;
               return;
            end if;
            Offset := Resolved;
         end;
      elsif CFI.Is_CFI (Fragment) then
         declare
            Resolved : constant Integer := (if Changed then CFI.Resolve (Doc, Fragment)
                                            else CFI.Resolve (S.Doc, Fragment));
         begin
            if Resolved < 0 then
               S.Notice := Invalid_URI;
               return;
            end if;
            Offset := Past_Breaks ((if Changed then Doc.Visible else S.Doc.Visible), Resolved);
         end;
      elsif Fragment /= "" then
         if Changed then
            Anchor := Documents.Anchor (Doc, Fragment);
            if Anchor /= 0 then
               Offset := Past_Breaks (Doc.Visible, Doc.Info (Anchor).First);
            end if;
         else
            Anchor := Documents.Anchor (S.Doc, Fragment);
            if Anchor /= 0 then
               Offset := Past_Breaks (S.Doc.Visible, S.Doc.Info (Anchor).First);
            end if;
         end if;
         if Anchor = 0 then
            S.Notice := Invalid_URI;
            return;
         end if;
      end if;
      if Changed then
         Layout.Reflow (Doc, Font, S.Options.Width, S.Height, S.Stop, Flow, S.Notice);
         if S.Notice /= OK then
            return;
         end if;
         if Reload then
            S.Page_Totals.Clear;
         end if;
         if At_Point.Spine /= Before.Spine or else S.Doc.Visible /= Doc.Visible then
            S.Match := 0;
            S.Match_End := 0;
            Clear_Selection (S);
         end if;
         --  A jump to another chapter keeps the one left in Farther, for
         --  its page to slide away.
         S.Farther := (others => <>);
         if not Reload and then At_Point.Spine /= Before.Spine and then not S.Flow.Rows.Is_Empty then
            S.Farther.Doc := S.Doc;
            Move (S.Farther.Flow, S.Flow);
            S.Farther.Options := S.Options;
            S.Farther.Height := S.Height;
         end if;
         S.Doc := Doc;
         Resolve_Marks (S);
         S.Flow.Items.Move (Flow.Items);
         S.Flow.Rows.Move (Flow.Rows);
         S.Flow.Decorations.Move (Flow.Decorations);
         S.Flow.Pages := Flow.Pages;
         S.Flow.Reservation := Flow.Reservation;
      end if;
      if Remember then
         Push (S.Past, Before);
         S.Future.Clear;
      end if;
      S.Page := Layout.Page_At (S.Flow, Offset);
   end Visit;

   --  Moves to the route's chapter and settles there, or, deferred to another chapter, stages a Leap.
   procedure Go (S : in out Session; Font : in out Textrender.Renderer; R : Route; Defer : Boolean);

   procedure Jump_To (S : in out Session; Font : in out Textrender.Renderer; Value : Locations.Anchor;
                      Mark : Natural := 0; Defer : Boolean := False) is
   begin
      Go (S, Font, (Target => (Value.Spine, Value.Offset), Logical => Value, Remember => True,
                    Then_Do => (if Mark = 0 then Plain else Show_Mark), Index => Mark, others => <>), Defer);
   end Jump_To;

   procedure Restore (S : in out Session; Font : in out Textrender.Renderer; Value : Locations.Anchor) is
   begin
      Visit (S, Font, (Value.Spine, Value.Offset), Reload => True, Logical => Value);
   end Restore;

   procedure Apply_Defaults (S : in out Session; Font : in out Textrender.Renderer;
                             Size : Positive; Publisher : Boolean) is
      Old : constant Styles.Preferences := S.Options;
   begin
      S.Options.Base_Size := Size;
      S.Options.Publisher := Publisher;
      Visit (S, Font, Here (S), Reload => True);
      if S.Notice /= OK then
         S.Options := Old;
      end if;
   end Apply_Defaults;

   --  The bytes of the file at Path, or of the files in the folder there
   --  and those below it; -1 when it cannot be read.
   function Size_On_Disk (Path : String) return Long_Long_Integer is
      use Ada.Directories;
      Total : Long_Long_Integer := 0;
      procedure Walk (Folder : String; Depth : Natural) is
         Search : Search_Type;
         Item : Directory_Entry_Type;
      begin
         Start_Search (Search, Folder, "", [Ordinary_File | Directory => True, others => False]);
         while More_Entries (Search) loop
            Get_Next_Entry (Search, Item);
            if Kind (Item) = Ordinary_File then
               Total := Total + Long_Long_Integer (Size (Item));
            elsif Depth < 32 and then Simple_Name (Item) not in "." | ".." then
               Walk (Full_Name (Item), Depth + 1);
            end if;
         end loop;
         End_Search (Search);
      end Walk;
   begin
      case Kind (Path) is
         when Ordinary_File => return Long_Long_Integer (Size (Path));
         when Directory =>
            Walk (Path, 0);
            return Total;
         when others => return -1;
      end case;
   exception
      when others => return -1;
   end Size_On_Disk;

   procedure Prepare (S : in out Session; Path : String; Width, Height : Positive;
                      Defaults : Styles.Preferences := (others => <>)) is
   begin
      S.Path := To_Unbounded_String (Path);
      S.Bytes := Size_On_Disk (Path);
      S.Query := Null_Unbounded_String;
      S.Pending := Idle;
      S.Page_Totals.Clear;
      Forget_Words (S);
      S.Search_Settings := (others => <>);
      S.Matches.Clear;
      Budgets.Release (S.Matches_Charge);
      S.Wrapped := False;
      S.Truncated := False;
      S.Target_Width := Width;
      S.Target_Height := Height;
      S.Past.Clear;
      S.Future.Clear;
      S.Marks.Clear;
      S.Aside.Clear;
      S.Current_Mark := 0;
      S.Writable := True;
      S.Reading_Speed := 0;
      S.Dirty := False;
      S.Reset_Pending := False;
      S.Save_Error_Pending := False;
      S.Options := (Defaults with delta Width => Width, Height => Height);
      S.Match := 0;
      S.Match_End := 0;
      Clear_Selection (S);
      S.Doc := (others => <>);
      S.Flow := (others => <>);
      S.Notes := (others => <>);
      S.Notes_Path := Null_Unbounded_String;
      S.Caret_Chapter := 0;
      Close_Picture (S);
      S.Pub := (others => <>);
      S.Guide := (others => <>);
      S.Page := 1;
      S.Notice := OK;
      S.Height := Height;
      Containers.Open (S.Book, Path, S.Stop, S.Status);
      if S.Status = OK then
         Publications.Load (S.Book, S.Stop, S.Pub, S.Status, Allow_Missing_Images => True,
                            Viewport => S.Options, Language => To_String (S.Language));
         if S.Pub.Missing_Images > 0 then
            S.Notice := Missing;
         end if;
      end if;
      if S.Status = OK then
         Navigation.Load (S.Book, S.Pub, S.Stop, S.Guide, S.Status);
      end if;
      if S.Status = OK then
         for C of S.Pub.Spine loop
            if C.Linear then
               Documents.Load (S.Book, S.Pub, C.ID, S.Stop, S.Doc, S.Status, S.Options, True,
                               Locked_Text => To_String (S.Locked_Text));
               if S.Status not in Invalid_XML | Unsupported_Content then
                  return;
               end if;
               S.Notice := S.Status;
            end if;
         end loop;
         if S.Status = OK then
            S.Status := Invalid_Package;
         end if;
      end if;
   end Prepare;

   procedure Finish (S : in out Session; Font : in out Textrender.Renderer) is
   begin
      if S.Status = OK then
         Layout.Reflow (S.Doc, Font, S.Options.Width, S.Height, S.Stop, S.Flow, S.Status);
      end if;
      S.Loading := False;
   end Finish;

   procedure Open (S : in out Session; Path : String; Font : in out Textrender.Renderer; Width, Height : Positive) is
   begin
      Prepare (S, Path, Width, Height);
      Finish (S, Font);
   end Open;

   --  The offset in S.Doc's Visible where a mapping location lies, or -1
   --  where it lies in another chapter or names nothing there.
   function Offset_Here (S : Session; L : Publications.Map_Location) return Integer is
      Fragment : constant String := To_String (L.Fragment);
   begin
      if Length (L.Path) = 0 then
         return (if CFI.Occurrence (S.Pub, Fragment) = Natural (S.Doc.Occurrence) then CFI.Resolve (S.Doc, Fragment)
                 else -1);
      elsif L.Path /= S.Doc.Path then
         return -1;
      elsif Fragment = "" then
         return 0;
      elsif CFI.Is_CFI (Fragment) then
         return CFI.Resolve (S.Doc, Fragment);
      end if;
      declare
         Anchor : constant Natural := Documents.Anchor (S.Doc, Fragment);
      begin
         return (if Anchor = 0 then -1 else S.Doc.Info (Anchor).First);
      end;
   end Offset_Here;

   procedure Reselect (S : in out Session; Font : in out Textrender.Renderer; Switched : out Boolean) is
      Want : Positive;
   begin
      Switched := False;
      if S.Status /= OK or else S.Pub.Renditions.Last_Index < 2 then
         return;
      end if;
      Want := Publications.Selected (S.Pub, S.Options, To_String (S.Language));
      if Want = S.Pub.Rendition then
         return;
      end if;
      declare
         Old_Pub : constant Publications.Publication := S.Pub;
         Old_Guide : constant Navigation.Guide := S.Guide;
         Leaving : constant Unbounded_String := S.Pub.Package_Path;
         Target : constant Unbounded_String := S.Pub.Renditions (Want).Path;
         Place : Natural := 1;
         New_Pub : Publications.Publication;
         Status : Code;
         Goal : Publications.Map_Location;
         Found : Boolean := False;
         Spine : Types.Occurrence_ID := 1;
         Kept, Back : Annotations.Vector;
      begin
         --  The first point of the mapping with a location on the page shown:
         --  one a visit to it would show.
         Points :
         for Point of S.Pub.Mapping loop
            for L of Point loop
               if L.Rendition = Leaving and then Offset_Here (S, L) >= 0
                 and then Layout.Page_At (S.Flow, Past_Breaks (S.Doc.Visible, Natural (Offset_Here (S, L)))) = S.Page
               then
                  for M of Point loop
                     if M.Rendition = Target then
                        Goal := M;
                        Found := True;
                        exit Points;
                     end if;
                  end loop;
               end if;
            end loop;
         end loop Points;
         for K in 1 .. S.Pub.Spine.Last_Index loop
            if S.Pub.Spine (K).ID = S.Doc.Occurrence then
               Place := K;
            end if;
         end loop;
         Publications.Load (S.Book, S.Stop, New_Pub, Status, Allow_Missing_Images => True, Only => Want);
         if Status /= OK or else New_Pub.Spine.Is_Empty then
            return;
         end if;
         S.Pub := New_Pub;
         --  Another rendition's chapters: its notes and caret are not these.
         S.Notes := (others => <>);
         S.Notes_Path := Null_Unbounded_String;
         S.Caret_Chapter := 0;
         Close_Picture (S);
         Forget_Words (S);
         Navigation.Load (S.Book, S.Pub, S.Stop, S.Guide, Status);
         if Status /= OK then
            S.Pub := Old_Pub;
            S.Guide := Old_Guide;
            return;
         end if;
         if Found and then Length (Goal.Path) = 0 then
            Found := CFI.Occurrence (S.Pub, To_String (Goal.Fragment)) /= 0;
            if Found then
               Spine := Types.Occurrence_ID (CFI.Occurrence (S.Pub, To_String (Goal.Fragment)));
            end if;
         elsif Found then
            Found := False;
            for C of S.Pub.Spine loop
               if S.Pub.Manifest (C.Reference).Path = Goal.Path then
                  Spine := C.ID;
                  Found := True;
                  exit;
               end if;
            end loop;
         end if;
         if Found then
            Visit (S, Font, (Spine, 0), To_String (Goal.Fragment), Reload => True);
         end if;
         if not Found or else S.Notice /= OK then
            Visit (S, Font, (S.Pub.Spine (Positive'Min (Place, S.Pub.Spine.Last_Index)).ID, 0), Reload => True);
         end if;
         if S.Notice /= OK then
            S.Pub := Old_Pub;
            S.Guide := Old_Guide;
            return;
         end if;
         --  The marks follow their renditions.
         for M of S.Marks loop
            Kept.Append ((M with delta Rendition => Leaving));
         end loop;
         for M of S.Aside loop
            if M.Rendition = Target then
               Back.Append ((M with delta Rendition => Null_Unbounded_String));
            else
               Kept.Append (M);
            end if;
         end loop;
         S.Marks.Move (Back);
         S.Aside.Move (Kept);
         S.Current_Mark := 0;
         Resolve_Marks (S);
         S.Past.Clear;
         S.Future.Clear;
         S.Dirty := True;
         Switched := True;
      end;
   end Reselect;

   procedure Set_Language (S : in out Session; Font : in out Textrender.Renderer; Value : String) is
      Switched : Boolean;
   begin
      S.Language := To_Unbounded_String (Value);
      Reselect (S, Font, Switched);
   end Set_Language;

   procedure Resize (S : in out Session; Font : in out Textrender.Renderer; Width, Height : Positive;
                     Area : Natural := 0) is
      Old : constant Styles.Preferences := S.Options;
      H : constant Positive := S.Height;
      Switched : Boolean;
   begin
      if S.Status = OK and then (Width /= Old.Width or else Height /= H or else Area /= Old.Area) then
         S.Options.Width := Width;
         S.Options.Area := Area;
         S.Options.Height := Height;
         S.Height := Height;
         Reselect (S, Font, Switched);
         if Switched then
            return;
         end if;
         Visit (S, Font, Here (S), Reload => True);
         if S.Notice /= OK then
            S.Options := Old;
            S.Height := H;
         end if;
      end if;
   end Resize;

   procedure Execute (S : in out Session; Font : in out Textrender.Renderer; Action : Command;
                      Defer : Boolean := False) is
      Old : constant Styles.Preferences := S.Options;
      Index : Integer := Positive (S.Doc.Occurrence);
      procedure Jump (From : Trail.Vector; Step : Follow_Up) is
      begin
         if not From.Is_Empty then
            Go (S, Font, (Target => From.Last_Element, Then_Do => Step, others => <>), Defer);
         end if;
      end Jump;
   begin
      if S.Status /= OK then
         return;
      end if;
      S.Notice := OK;
      case Action is
         when Next | Previous | Next_Chapter | Previous_Chapter =>
            if Action = Next and then S.Page < S.Flow.Pages then
               S.Page := S.Page + 1;
            elsif Action = Previous and then S.Page > 1 then
               S.Page := S.Page - 1;
            elsif Action in Next | Previous and then Ready (S, Action = Next) then
               --  The chapter next to this one is laid out already: take it
               --  at once, keeping this one beside it.
               Adopt (S, Action = Next);
            else
               loop
                  Index := Index + (if Action in Next | Next_Chapter then 1 else -1);
                  exit when Index not in 1 .. S.Pub.Spine.Last_Index;
                  if S.Pub.Spine (Index).Linear then
                     Go (S, Font, (Target => (S.Pub.Spine (Index).ID, (if Action = Previous then Natural'Last else 0)),
                                   others => <>), Defer);
                     exit;
                  end if;
               end loop;
            end if;
         when First => S.Page := 1;
         when Last => S.Page := S.Flow.Pages;
         when Back => Jump (S.Past, Step_Back);
         when Forward => Jump (S.Future, Step_Forward);
         when Bookmark =>
            if Mark_At_Page (S) /= 0 then
               Remove (S, Mark_At_Page (S));
            else
               Annotate (S, "", Gold, True);
            end if;
         when Next_Mark =>
            if not S.Marks.Is_Empty then
               S.Current_Mark := S.Current_Mark mod S.Marks.Last_Index + 1;
               Jump_To (S, Font, S.Marks.Element (S.Current_Mark).First, S.Current_Mark, Defer);
            end if;
         when Larger | Smaller | Reset | Toggle_Styles =>
            case Action is
               when Larger => S.Options.Base_Size := Integer'Min (72, Old.Base_Size + 2);
               when Smaller => S.Options.Base_Size := Integer'Max (8, Old.Base_Size - 2);
               when Reset => S.Options.Base_Size := 18;
               when others => S.Options.Publisher := not Old.Publisher;
            end case;
            Visit (S, Font, Here (S), Reload => True);
            if S.Notice /= OK then
               S.Options := Old;
            end if;
      end case;
   end Execute;

   procedure Start_Over (S : in out Session; Font : in out Textrender.Renderer; Defer : Boolean := False) is
   begin
      S.Marks.Clear;
      S.Reading_Speed := 0;
      S.Aside.Clear;
      S.Current_Mark := 0;
      S.Past.Clear;
      S.Future.Clear;
      for C of S.Pub.Spine loop
         if C.Linear then
            Go (S, Font, (Target => (C.ID, 0), others => <>), Defer);
            return;
         end if;
      end loop;
   end Start_Over;

   procedure Follow (S : in out Session; Font : in out Textrender.Renderer; Target : Navigation.Link;
                     Defer : Boolean := False) is
   begin
      if Target.Accessible then
         Go (S, Font, (Target => (Target.Occurrence, 0), Fragment => Target.Fragment, Remember => True,
                       others => <>), Defer);
      else
         S.Notice := Invalid_URI;
      end if;
   end Follow;

   procedure Go_To_CFI (S : in out Session; Font : in out Textrender.Renderer; Value : String;
                        Defer : Boolean := False) is
      Occurrence : constant Natural := CFI.Occurrence (S.Pub, Value);
   begin
      if Occurrence = 0 then
         S.Notice := Invalid_URI;
      else
         Go (S, Font, (Target => (Types.Occurrence_ID (Occurrence), 0), Fragment => To_Unbounded_String (Value),
                       Remember => True, others => <>), Defer);
      end if;
   end Go_To_CFI;

   procedure Activate (S : in out Session; Font : in out Textrender.Renderer; X, Y : Float; Page : Natural := 0) is
      Ignored : Unbounded_String;
   begin
      Activate (S, Font, X, Y, Page, Ignored);
   end Activate;

   function Drawn_Link (S : Session; G : Positive; X, Y : Float) return Natural is
   begin
      if not S.Doc.Pictures.Contains (S.Flow.Items (G).Node) then
         return 0;
      end if;
      declare
         P : Media.Picture renames S.Doc.Pictures.Constant_Reference (S.Flow.Items (G).Node);
      begin
         for Row of S.Flow.Rows loop
            if G in Row.Start_Glyph .. Row.End_Glyph and then Row.Width > 0.0 and then Row.Height > 0.0 then
               declare
                  U : constant Float := (X - Row.X - S.Flow.Items (G).X) / Row.Width * Float (P.Width);
                  V : constant Float := (Y - Row.Y) / Row.Height * Float (P.Height);
               begin
                  for K in reverse 1 .. P.Links.Last_Index loop
                     if U >= P.Links (K).X0 and then U < P.Links (K).X1 and then V >= P.Links (K).Y0
                       and then V < P.Links (K).Y1
                     then
                        return K;
                     end if;
                  end loop;
               end;
               return 0;
            end if;
         end loop;
      end;
      return 0;
   end Drawn_Link;

   function Link_At (S : Session; X, Y : Float; Page : Natural := 0) return Boolean is
      G : constant Natural :=
        (if S.Flow.Items.Is_Empty then 0 else Layout.Hit (S.Flow, (if Page = 0 then S.Page else Page), X, Y));
   begin
      if G = 0 then
         return False;
      elsif S.Doc.Pictures.Contains (S.Flow.Items (G).Node) then
         return Drawn_Link (S, G, X, Y) /= 0;
      else
         return S.Doc.Info (S.Flow.Items (G).Node).Link_Node /= 0;
      end if;
   end Link_At;

   --  The link node at X, Y on the page, 0 for none or a drawing.
   function Link_Node_At (S : Session; X, Y : Float; Page : Natural) return Natural is
      G : constant Natural :=
        (if S.Flow.Items.Is_Empty then 0 else Layout.Hit (S.Flow, (if Page = 0 then S.Page else Page), X, Y));
   begin
      if G = 0 or else S.Doc.Pictures.Contains (S.Flow.Items (G).Node) then
         return 0;
      end if;
      return S.Doc.Info (S.Flow.Items (G).Node).Link_Node;
   end Link_Node_At;

   --  The file of the reading order or manifest the link at X, Y leads into
   --  for a note, where it is not this chapter's or the notes loaded last;
   --  "" otherwise.
   function Note_Source (S : Session; X, Y : Float; Page : Natural) return Unbounded_String is
      N : constant Natural := Link_Node_At (S, X, Y, Page);
   begin
      if N = 0 then
         return Null_Unbounded_String;
      end if;
      declare
         Reference : constant URIs.Target := S.Doc.Info (N).Reference;
      begin
         if not Reference.Valid or else Length (Reference.Fragment) = 0 or else Reference.Path = S.Doc.Path
           or else Reference.Path = S.Notes_Path
         then
            return Null_Unbounded_String;
         end if;
         for C of S.Pub.Spine loop
            if S.Pub.Manifest (C.Reference).Path = Reference.Path then
               return Reference.Path;
            end if;
         end loop;
         for Item of S.Pub.Manifest loop
            if Item.Path = Reference.Path and then Item.Media_Type = "application/xhtml+xml" then
               return Reference.Path;
            end if;
         end loop;
         return Null_Unbounded_String;
      end;
   end Note_Source;

   --  Build the notes from Path, a file Note_Source gave.
   procedure Load_Notes (S : in out Session; Path : Unbounded_String) is
      Status : Errors.Code := Read_Error;
      procedure Keep is
      begin
         if Status = OK then
            S.Notes_Path := Path;
         else
            S.Notes := (others => <>);
            S.Notes_Path := Null_Unbounded_String;
         end if;
      end Keep;
   begin
      for C of S.Pub.Spine loop
         if S.Pub.Manifest (C.Reference).Path = Path then
            Documents.Load (S.Book, S.Pub, C.ID, S.Stop, S.Notes, Status, S.Options,
                            Locked_Text => To_String (S.Locked_Text));
            Keep;
            return;
         end if;
      end loop;
      --  A notes file the manifest lists outside the reading order: built
      --  as if it ended the spine, in a copy of the publication.
      for C in S.Pub.Manifest.Iterate loop
         if Publications.Manifest_Maps.Element (C).Path = Path then
            declare
               Extended : Publications.Publication := S.Pub;
            begin
               Extended.Spine.Append
                 (Publications.Chapter'(ID => Types.Occurrence_ID (Extended.Spine.Last_Index + 1),
                   Reference => Publications.Manifest_Maps.Key (C), Linear => False, others => <>));
               Documents.Load (S.Book, Extended, Extended.Spine.Last_Element.ID, S.Stop, S.Notes, Status,
                               S.Options, Locked_Text => To_String (S.Locked_Text));
            end;
            exit;
         end if;
      end loop;
      Keep;
   end Load_Notes;

   procedure Prepare_Note (S : in out Session; X, Y : Float; Page : Natural := 0) is
      Path : constant Unbounded_String := Note_Source (S, X, Y, Page);
   begin
      if Length (Path) > 0 and then not S.Loading then
         Load_Notes (S, Path);
      end if;
   end Prepare_Note;

   function Ask_Note (S : in out Session; X, Y : Float; Page : Natural := 0) return Boolean is
      Path : constant Unbounded_String := Note_Source (S, X, Y, Page);
   begin
      if Length (Path) = 0 or else S.Loading or else S.Pending /= Idle then
         return False;
      end if;
      S.Notes_Wanted := Path;
      S.Pending := Look_Note;
      return True;
   end Ask_Note;

   function Ask_Media
     (S : in out Session; Path : String; Track : String := ""; Chapters : String := ""; Descriptions : String := "")
      return Boolean
   is
   begin
      if S.Loading or else S.Pending /= Idle then
         return False;
      end if;
      S.Media_Wanted := To_Unbounded_String (Path);
      S.Track_Wanted := To_Unbounded_String (Track);
      S.Chapters_Wanted := To_Unbounded_String (Chapters);
      S.Descriptions_Wanted := To_Unbounded_String (Descriptions);
      S.Pending := Load_Media;
      return True;
   end Ask_Media;

   procedure Box_Of
     (S : Session; Node : Positive; X, Y, Width, Height : out Float; Found : out Boolean; Page : Natural := 0)
   is
      On : constant Positive := (if Page = 0 then S.Page else Page);
   begin
      X := 0.0;
      Y := 0.0;
      Width := 0.0;
      Height := 0.0;
      Found := False;
      for Row of S.Flow.Rows loop
         if Row.Page = On then
            for I in Row.Start_Glyph .. Row.End_Glyph loop
               if S.Flow.Items (I).Node = Node then
                  X := Row.X + S.Flow.Items (I).X;
                  Y := Row.Y;
                  Width := Row.Width;
                  Height := Row.Height;
                  Found := True;
                  return;
               end if;
            end loop;
         end if;
      end loop;
   end Box_Of;

   function Picture_At (S : Session; X, Y : Float; Page : Natural := 0) return Natural is
      G : constant Natural :=
        (if S.Flow.Items.Is_Empty then 0 else Layout.Hit (S.Flow, (if Page = 0 then S.Page else Page), X, Y));
   begin
      if G = 0 or else not S.Doc.Pictures.Contains (S.Flow.Items (G).Node)
        or else S.Doc.Videos.Contains (S.Flow.Items (G).Node)
        or else S.Doc.Info (S.Flow.Items (G).Node).Link_Node /= 0 or else Drawn_Link (S, G, X, Y) /= 0
      then
         return 0;
      end if;
      return S.Flow.Items (G).Node;
   end Picture_At;

   function Video_At (S : Session; X, Y : Float; Page : Natural := 0) return Natural is
      G : constant Natural :=
        (if S.Flow.Items.Is_Empty then 0 else Layout.Hit (S.Flow, (if Page = 0 then S.Page else Page), X, Y));
   begin
      if G = 0 or else not S.Doc.Videos.Contains (S.Flow.Items (G).Node)
        or else S.Doc.Info (S.Flow.Items (G).Node).Link_Node /= 0
      then
         return 0;
      end if;
      return S.Flow.Items (G).Node;
   end Video_At;

   function On_Pages (S : Session; Node : Positive; First, Last : Natural) return Boolean is
   begin
      for Row of S.Flow.Rows loop
         if Row.Page in First .. Last then
            for I in Row.Start_Glyph .. Row.End_Glyph loop
               if S.Flow.Items (I).Node = Node then
                  return True;
               end if;
            end loop;
         end if;
      end loop;
      return False;
   end On_Pages;

   function First_Video (S : Session; Page : Natural := 0) return Natural is
      On : constant Positive := (if Page = 0 then S.Page else Page);
   begin
      for Row of S.Flow.Rows loop
         if Row.Page = On then
            for I in Row.Start_Glyph .. Row.End_Glyph loop
               if S.Doc.Videos.Contains (S.Flow.Items (I).Node) then
                  return S.Flow.Items (I).Node;
               end if;
            end loop;
         end if;
      end loop;
      return 0;
   end First_Video;

   function First_Picture (S : Session; Page : Natural := 0) return Natural is
      On : constant Positive := (if Page = 0 then S.Page else Page);
   begin
      for Row of S.Flow.Rows loop
         if Row.Page = On then
            for I in Row.Start_Glyph .. Row.End_Glyph loop
               if S.Doc.Pictures.Contains (S.Flow.Items (I).Node) then
                  return S.Flow.Items (I).Node;
               end if;
            end loop;
         end if;
      end loop;
      return 0;
   end First_Picture;

   function View_Picture (S : in out Session; Node : Positive) return Boolean is
   begin
      Close_Picture (S);
      if not S.Doc.Pictures.Contains (Node) then
         return False;
      end if;
      S.Viewed := Node;
      S.Viewed_Chapter := Natural (S.Doc.Occurrence);
      if not S.Doc.Info (Node).Reference.Valid or else S.Loading or else S.Pending /= Idle then
         return False;
      end if;
      S.Large_Wanted := S.Doc.Info (Node).Reference.Path;
      S.Pending := Look_Picture;
      return True;
   end View_Picture;

   procedure Close_Picture (S : in out Session) is
   begin
      S.Viewed := 0;
      S.Viewed_Chapter := 0;
      S.Large := (others => <>);
      S.Large_Wanted := Null_Unbounded_String;
   end Close_Picture;

   function Viewing (S : Session) return Boolean is
     (S.Viewed /= 0 and then S.Viewed_Chapter = Natural (S.Doc.Occurrence)
      and then S.Doc.Pictures.Contains (S.Viewed));

   function Viewed_Picture (S : Session) return Media.Picture is
     (if S.Large.Width > 0 then S.Large else S.Doc.Pictures (S.Viewed));

   function Picture_Name (S : Session) return String is
      Mark : constant String := Character'Val (16#EF#) & Character'Val (16#BF#) & Character'Val (16#BC#);
      --  Item without the marks that stand in for pictures.
      function Without_Marks (Item : String) return String is
         At_Mark : constant Natural := Ada.Strings.Fixed.Index (Item, Mark);
      begin
         return (if At_Mark = 0 then Item
                 else Item (Item'First .. At_Mark - 1) & Without_Marks (Item (At_Mark + 3 .. Item'Last)));
      end Without_Marks;
   begin
      return Ada.Strings.Fixed.Trim
        (Without_Marks (Slice (S.Doc.Visible, S.Doc.Info (S.Viewed).First + 1, S.Doc.Info (S.Viewed).Limit)),
         Ada.Strings.Both);
   end Picture_Name;

   --  The note at Target, trimmed, cut to Max_Note at a character.
   function Note_Text (Doc : Documents.Chapter; Target : Positive) return String is
      Blank : constant Ada.Strings.Maps.Character_Set :=
        Ada.Strings.Maps.To_Set (' ' & ASCII.LF & ASCII.CR & ASCII.HT);
   begin
         declare
            Note : constant String :=
              Ada.Strings.Fixed.Trim
                (To_String (Documents.Own_Text (Doc, Doc.Info (Target).First, Doc.Info (Target).Limit)),
                 Blank, Blank);
            Last : Natural := Note'Last;
         begin
            if Note'Length <= Max_Note then
               return Note;
            end if;
            Last := Note'First + Max_Note - 1;
            --  Not inside a UTF-8 character: back off its continuation bytes.
            while Last > Note'First and then Character'Pos (Note (Last + 1)) in 16#80# .. 16#BF# loop
               Last := Last - 1;
            end loop;
            return Note (Note'First .. Last) & Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A6#);
         end;
   end Note_Text;

   function Note_At (S : Session; X, Y : Float; Page : Natural := 0) return String is
      use type Documents.Role;
      N : constant Natural := Link_Node_At (S, X, Y, Page);
   begin
      if N = 0 then
         return "";
      end if;
      declare
         Link : Documents.Node renames S.Doc.Info (N);
         Here : constant Boolean := Link.Reference.Valid and then Link.Reference.Path = S.Doc.Path;
         There : constant Boolean :=
           not Here and then Link.Reference.Valid and then Length (S.Notes_Path) > 0
           and then Link.Reference.Path = S.Notes_Path;
         Target : constant Natural :=
           (if (Here or else There) and then Length (Link.Reference.Fragment) > 0
            then (if Here then Documents.Anchor (S.Doc, To_String (Link.Reference.Fragment))
                  else Documents.Anchor (S.Notes, To_String (Link.Reference.Fragment)))
            else 0);
      begin
         if Target = 0 or else (Here and then Target = N) then
            return "";
         end if;
         declare
            function Answer (Doc : Documents.Chapter) return String is
              (if Link.Kind = Documents.Note_Reference or else Doc.Info (Target).Kind = Documents.Footnote
               then Note_Text (Doc, Target) else "");
         begin
            return (if Here then Answer (S.Doc) else Answer (S.Notes));
         end;
      end;
   end Note_At;

   procedure Activate (S : in out Session; Font : in out Textrender.Renderer; X, Y : Float; Page : Natural;
                       Web_Address : out Unbounded_String; Defer : Boolean := False) is
      G : constant Natural := Layout.Hit (S.Flow, (if Page = 0 then S.Page else Page), X, Y);
      N : Natural;
      Link : Documents.Node;
   begin
      Web_Address := Null_Unbounded_String;
      if G = 0 then
         return;
      end if;
      N := S.Doc.Info (S.Flow.Items (G).Node).Link_Node;
      --  A link in a drawing: the last of them, drawn above, under the click.
      if S.Doc.Pictures.Contains (S.Flow.Items (G).Node) then
         declare
            P : Media.Picture renames S.Doc.Pictures (S.Flow.Items (G).Node);
            K : constant Natural := Drawn_Link (S, G, X, Y);
         begin
            if K /= 0 then
               declare
                  Href : constant String := To_String (P.Links (K).Href);
               begin
                  if URIs.Web_Link (Href) then
                     Web_Address := P.Links (K).Href;
                     return;
                  end if;
                  Link.Reference := URIs.Resolve (To_String (S.Doc.Path), Href);
                  N := Natural'Last;
               end;
            end if;
         end;
      end if;
      if N = 0 then
         return;
      elsif N /= Natural'Last then
         Link := S.Doc.Info (N);
      end if;
      declare
      begin
         if Length (Link.Web_Address) > 0 then
            Web_Address := Link.Web_Address;
            return;
         elsif Link.Reference.Valid and then Link.Reference.Path = S.Pub.Package_Path
           and then CFI.Occurrence (S.Pub, To_String (Link.Reference.Fragment)) /= 0
         then
            --  A link into the package by an EPUB CFI.
            Go (S, Font,
                (Target => (Types.Occurrence_ID (CFI.Occurrence (S.Pub, To_String (Link.Reference.Fragment))), 0),
                 Fragment => Link.Reference.Fragment, Remember => True, others => <>), Defer);
            return;
         elsif Link.Reference.Valid then
            for C of S.Pub.Spine loop
               if S.Pub.Manifest (C.Reference).Path = Link.Reference.Path then
                  Go (S, Font, (Target => (C.ID, 0), Fragment => Link.Reference.Fragment, Remember => True,
                                others => <>), Defer);
                  return;
               end if;
            end loop;
         end if;
         S.Notice := Invalid_URI;
      end;
   end Activate;

   function Doc_Formula (S : Session; G : Layout.Glyph) return Natural is
     (if G.Node <= S.Doc.Info.Last_Index then S.Doc.Info (G.Node).Formula else 0);

   procedure Drag (S : in out Session; X1, Y1, X2, Y2 : Float;
                   Page_1, Page_2 : Natural := 0) is
      A : constant Natural := Layout.Hit (S.Flow, (if Page_1 = 0 then S.Page else Page_1), X1, Y1);
      B : constant Natural := Layout.Hit (S.Flow, (if Page_2 = 0 then S.Page else Page_2), X2, Y2);
      --  Where a glyph's text ends; for a formula's rule, box or fence, which
      --  covers none from where its element's text starts, where that ends.
      function Limit_Of (G : Layout.Glyph) return Natural is
        (if G.Limit > G.First or else Doc_Formula (S, G) = 0 then G.Limit else S.Doc.Info (G.Node).Limit);
   begin
      Clear_Selection (S);
      if A /= 0 and then B /= 0 then
         S.Selection_Start := Natural'Min (S.Flow.Items (A).First, S.Flow.Items (B).First);
         S.Selection_End := Natural'Max (Limit_Of (S.Flow.Items (A)), Limit_Of (S.Flow.Items (B)));
         S.Extending_Left := S.Flow.Items (B).First < S.Flow.Items (A).First;
      end if;
   end Drag;

   procedure Select_Around (S : in out Session; X, Y : Float; Page : Natural := 0; Paragraph : Boolean := False) is
      G : constant Natural := Layout.Hit (S.Flow, (if Page = 0 then S.Page else Page), X, Y);
      Text : constant String := To_String (S.Doc.Visible);
      At_Byte : Natural;
      First, Limit : Natural;
   begin
      if G = 0 then
         return;
      end if;
      At_Byte := Natural'Min (S.Flow.Items (G).First, Text'Length);
      --  The paragraph: from after the line break before to the one after.
      First := At_Byte;
      while First > 0 and then Text (Text'First + First - 1) /= ASCII.LF loop
         First := First - 1;
      end loop;
      Limit := At_Byte;
      while Limit < Text'Length and then Text (Text'First + Limit) /= ASCII.LF loop
         Limit := Limit + 1;
      end loop;
      if not Paragraph and then Limit > First and then I18N.Segmentation.Available then
         --  The word segment in it holding the byte clicked.
         declare
            use I18N.Segmentation;
            Points : constant Offset_Array := Boundaries (Text (Text'First + First .. Text'First + Limit - 1), Word);
         begin
            for I in Points'First .. Points'Last - 1 loop
               if First + Points (I + 1) - 1 > At_Byte then
                  Limit := First + Points (I + 1) - 1;
                  First := First + Points (I) - 1;
                  exit;
               end if;
            end loop;
         end;
      end if;
      if Limit > First then
         Clear_Selection (S);
         S.Selection_Start := First;
         S.Selection_End := Limit;
      end if;
   end Select_Around;

   function Speak_From (S : in out Session; From : Natural) return Boolean is
      First, Limit : Natural;
      Text : constant String := To_String (S.Doc.Visible);
   begin
      if not Sentences.Next (Text, From, First, Limit) then
         Stop_Speaking (S);
         return False;
      end if;
      S.Spoken := First;
      S.Spoken_End := Limit;
      S.Spoken_In := S.Doc.Occurrence;
      S.Page := Layout.Page_At (S.Flow, First);
      return True;
   end Speak_From;

   function Reading_Start (S : Session) return Natural is
     (if S.Selection_End > S.Selection_Start then S.Selection_Start else Here (S).Offset);

   function Spoken_Text (S : Session) return String is
   begin
      if S.Spoken_End = 0 or else S.Spoken_In /= S.Doc.Occurrence or else S.Spoken_End > Length (S.Doc.Visible)
      then
         return "";
      end if;
      --  A sentence ends at a line break, so holds none.
      return Slice (S.Doc.Visible, S.Spoken + 1, S.Spoken_End);
   end Spoken_Text;

   function Narration_Path (S : Session) return String is
   begin
      if S.Status /= OK then
         return "";
      end if;
      for Item of S.Pub.Spine loop
         if Item.ID = S.Doc.Occurrence then
            declare
               Overlay : constant Unbounded_String :=
                 (if S.Pub.Manifest.Contains (Item.Idref) then S.Pub.Manifest (Item.Idref).Overlay
                  else Null_Unbounded_String);
            begin
               if Overlay /= "" and then S.Pub.Manifest.Contains (Overlay)
                 and then S.Pub.Manifest (Overlay).Media_Type = "application/smil+xml"
               then
                  return To_String (S.Pub.Manifest (Overlay).Path);
               end if;
            end;
            return "";
         end if;
      end loop;
      return "";
   end Narration_Path;

   --  What the chapter's own text says of each clip's element and the
   --  elements around it (Overlays.Element_Kinds): its kinds added to the
   --  narration file's, and, where the file names no escapable structure,
   --  the outermost escapable one in the text escaped to past the last clip
   --  read inside it.
   procedure Mark_From_Text (S : in out Session) is
      EPUB : constant String := "http://www.idpf.org/2007/ops";
      Doc : Documents.Chapter renames S.Doc;
      Outer : array (1 .. Natural (S.Narration.Length)) of Natural := [others => 0];
   begin
      for I in Outer'Range loop
         declare
            Clip : Overlays.Clip renames S.Narration (I);
            N : Natural :=
              (if Length (Clip.Fragment) = 0 then 0 else Documents.Anchor (Doc, To_String (Clip.Fragment)));
         begin
            while N /= 0 loop
               if not Doc.Tree (N).Is_Text then
                  declare
                     E : XML.Element renames Doc.Tree (N);
                     Kinds : Overlays.Kind_Set;
                     Escapes : Boolean;
                  begin
                     exit when To_String (E.Name) = "body";
                     Overlays.Element_Kinds
                       (To_String (E.Name), XML.Get (E, "type", EPUB), XML.Get (E, "role"), Kinds, Escapes);
                     for K in Overlays.Skippable loop
                        Clip.Kinds (K) := Clip.Kinds (K) or else Kinds (K);
                     end loop;
                     if Escapes then
                        Outer (I) := N;
                     end if;
                  end;
               end if;
               N := Doc.Tree (N).Parent;
            end loop;
         end;
      end loop;
      for I in Outer'Range loop
         if Outer (I) /= 0 and then S.Narration (I).Escape_End = 0 then
            for J in I .. Outer'Last loop
               exit when Outer (J) /= Outer (I);
               S.Narration (I).Escape_End := Natural'Max (S.Narration (I).Escape_End, S.Narration (J).Par);
            end loop;
         end if;
      end loop;
   end Mark_From_Text;

   procedure Load_Narration (S : in out Session; Stop : Jobs.Cancellation; Status : out Errors.Code) is
      Path : constant String := Narration_Path (S);
      Chapter_Path : Unbounded_String;
   begin
      S.Narration.Clear;
      S.Narrated := 0;
      S.Narration_In := S.Doc.Occurrence;
      Status := Missing;
      if Path = "" then
         return;
      end if;
      for Item of S.Pub.Spine loop
         if Item.ID = S.Doc.Occurrence and then S.Pub.Manifest.Contains (Item.Idref) then
            Chapter_Path := S.Pub.Manifest (Item.Idref).Path;
         end if;
      end loop;
      declare
         Data : constant Containers.Resource := Containers.Read (S.Book, Path, Stop, 4_194_304);
      begin
         if Data.Status /= OK then
            Status := Data.Status;
            return;
         end if;
         Overlays.Parse (To_String (Data.Data), Path, To_String (Chapter_Path), Stop, S.Narration, Status);
      end;
      declare
         Kept : Overlays.Clips.Vector;
      begin
         for Clip of S.Narration loop
            if Containers.Contains (S.Book, To_String (Clip.Audio)) then
               Kept.Append (Clip);
            end if;
         end loop;
         S.Narration := Kept;
      end;
      Mark_From_Text (S);
      if Status = OK and then S.Narration.Is_Empty then
         Status := Missing;
      end if;
   end Load_Narration;

   procedure Narrate (S : in out Session; Index : Positive) is
      Clip : Overlays.Clip renames S.Narration (Index);
      Fragment : constant String := To_String (Clip.Fragment);
      Node : constant Natural := (if Fragment = "" then 0 else Documents.Anchor (S.Doc, Fragment));
   begin
      S.Narrated := Index;
      S.Spoken_In := S.Doc.Occurrence;
      if Fragment = "" then
         S.Spoken := 0;
         S.Spoken_End := Length (S.Doc.Visible);
      elsif Node /= 0 and then S.Doc.Info (Node).Limit > S.Doc.Info (Node).First then
         S.Spoken := S.Doc.Info (Node).First;
         S.Spoken_End := S.Doc.Info (Node).Limit;
      else
         S.Spoken := 0;
         S.Spoken_End := 0;
         return;
      end if;
      if S.Spoken_End > 0 then
         S.Page := Layout.Page_At (S.Flow, S.Spoken);
      end if;
   end Narrate;

   function Narrate_From (S : in out Session; From : Natural) return Natural is
      After : Natural := 0;
   begin
      if S.Narration.Is_Empty or else S.Narration_In /= S.Doc.Occurrence then
         return 0;
      end if;
      for I in S.Narration.First_Index .. S.Narration.Last_Index loop
         declare
            Fragment : constant String := To_String (S.Narration (I).Fragment);
            Node : constant Natural := (if Fragment = "" then 0 else Documents.Anchor (S.Doc, Fragment));
         begin
            if Node /= 0 then
               if S.Doc.Info (Node).First <= From and then From < S.Doc.Info (Node).Limit then
                  After := I;
                  exit;
               elsif After = 0 and then S.Doc.Info (Node).First >= From then
                  After := I;
               end if;
            end if;
         end;
      end loop;
      if After = 0 then
         After := S.Narration.Last_Index;
      end if;
      if Overlays.Skipped (S.Narration (After), S.Skip) then
         After := Next_Clip (S, After);
         if After = 0 then
            return 0;
         end if;
      end if;
      Narrate (S, After);
      return After;
   end Narrate_From;

   function Next_Clip (S : Session; After : Natural) return Natural is
   begin
      for I in After + 1 .. S.Narration.Last_Index loop
         if not Overlays.Skipped (S.Narration (I), S.Skip) then
            return I;
         end if;
      end loop;
      return 0;
   end Next_Clip;

   function Escape_Clip (S : Session) return Natural is
   begin
      if S.Narrated = 0 or else S.Narrated > S.Narration.Last_Index
        or else S.Narration (S.Narrated).Escape_End = 0
      then
         return Natural'Last;
      end if;
      for I in S.Narrated + 1 .. S.Narration.Last_Index loop
         if S.Narration (I).Par > S.Narration (S.Narrated).Escape_End
           and then not Overlays.Skipped (S.Narration (I), S.Skip)
         then
            return I;
         end if;
      end loop;
      return 0;
   end Escape_Clip;

   function Moved_Away (S : Session) return Boolean is
     (S.Spoken_End > 0
      and then (not Types."=" (S.Spoken_In, S.Doc.Occurrence) or else Layout.Page_At (S.Flow, S.Spoken) /= S.Page));

   function Narration_Paint (S : Session; Node : Natural) return Styles.Narration_Paint is
      use type Styles.Paints.Cursor;
      use type Styles.Paint_Sets.Cursor;
      Doc : Documents.Chapter renames S.Doc;
      Result : Styles.Narration_Paint;
      --  Take what Map paints Node with, and the elements above it as far as
      --  Top, each field from the nearest that sets it.
      procedure Take (Map : Styles.Paints.Map; Top : Natural) is
         N : Natural := Node;
         Own_Ink : Boolean := False;
         Found : Styles.Paints.Cursor;
      begin
         while N /= 0 loop
            Found := Map.Find (N);
            if Found /= Styles.Paints.No_Element then
               declare
                  P : constant Styles.Narration_Paint := Styles.Paints.Element (Found);
               begin
                  if Length (Result.Ink) = 0 and then not Own_Ink then
                     Result.Ink := P.Ink;
                  end if;
                  if Length (Result.Paper) = 0 then
                     Result.Paper := P.Paper;
                  end if;
                  if not Result.Decorated and then P.Decorated then
                     Result.Decorated := True;
                     Result.Underline := P.Underline;
                     Result.Strike := P.Strike;
                  end if;
                  if not Result.Weighted and then P.Weighted then
                     Result.Weighted := True;
                     Result.Bold := P.Bold;
                  end if;
                  if not Result.Slanted and then P.Slanted then
                     Result.Slanted := True;
                     Result.Italic := P.Italic;
                  end if;
                  --  The nearest border: drawn round all of that element's
                  --  text.
                  if not Result.Faded_Set and then P.Faded_Set then
                     Result.Faded_Set := True;
                     Result.Opacity := P.Opacity;
                  end if;
                  if Result.Outline_Width = 0 and then P.Outline_Width > 0 then
                     Result.Outline_Width := P.Outline_Width;
                     Result.Outline_Ink := P.Outline_Ink;
                  end if;
                  if not Result.Shadow_Set and then P.Shadow_Set then
                     Result.Shadow_Set := True;
                     Result.Shadowed := P.Shadowed;
                     Result.Shadow_X := P.Shadow_X;
                     Result.Shadow_Y := P.Shadow_Y;
                     Result.Shadow_Blur := P.Shadow_Blur;
                     Result.Shadow_Ink := P.Shadow_Ink;
                  end if;
                  --  A box shadow, as a border, is the nearest element's.
                  if not Result.Box_Set and then P.Box_Set then
                     Result.Box_Set := True;
                     Result.Box_Shadowed := P.Box_Shadowed;
                     Result.Box_X := P.Box_X;
                     Result.Box_Y := P.Box_Y;
                     Result.Box_Blur := P.Box_Blur;
                     Result.Box_Spread := P.Box_Spread;
                     Result.Box_Ink := P.Box_Ink;
                  end if;
                  if not Result.Bordered and then P.Bordered then
                     Result.Bordered := True;
                     Result.Border_Width := P.Border_Width;
                     Result.Border_Ink := P.Border_Ink;
                  end if;
               end;
            end if;
            exit when N = Top;
            declare
               Parent : constant Natural := Doc.Tree (N).Parent;
            begin
               if Parent /= 0 and then not Doc.Tree (N).Is_Text
                 and then Doc.Info (N).Style.Foreground /= Doc.Info (Parent).Style.Foreground
               then
                  Own_Ink := True;
               end if;
               N := Parent;
            end;
         end loop;
      end Take;
   begin
      if S.Spoken_End = 0 or else S.Narrated = 0 or else S.Narrated > S.Narration.Last_Index
        or else not Types."=" (S.Narration_In, Doc.Occurrence) or else not Types."=" (S.Spoken_In, Doc.Occurrence)
        or else Node = 0 or else Node > Doc.Tree.Last_Index
      then
         return Result;
      end if;
      declare
         Fragment : constant String := To_String (S.Narration (S.Narrated).Fragment);
         Read : Natural := (if Fragment = "" then 0 else Documents.Anchor (Doc, Fragment));
      begin
         if Fragment = "" then
            for I in 1 .. Doc.Tree.Last_Index loop
               if not Doc.Tree (I).Is_Text and then Doc.Tree (I).Name = "body" then
                  Read := I;
                  exit;
               end if;
            end loop;
         end if;
         --  The element read, its descendants, and the later siblings its
         --  class reaches (+ or ~): all in its map.
         if Read /= 0 and then Node >= Read then
            declare
               Found : constant Styles.Paint_Sets.Cursor := Doc.Active_Paints.Find (Read);
            begin
               if Found /= Styles.Paint_Sets.No_Element then
                  Take (Doc.Active_Paints.Constant_Reference (Found), Read);
               end if;
            end;
         end if;
      end;
      if not Doc.Playing_Paints.Is_Empty then
         Take (Doc.Playing_Paints, 0);
      end if;
      return Result;
   end Narration_Paint;

   procedure Stop_Speaking (S : in out Session) is
   begin
      S.Spoken := 0;
      S.Spoken_End := 0;
   end Stop_Speaking;

   procedure Reshape (S : in out Session; Font : in out Textrender.Renderer) is
      Doc : Documents.Chapter renames S.Doc;
      Narrating : constant Boolean :=
        S.Spoken_End > 0 and then S.Narrated in 1 .. S.Narration.Last_Index
        and then Types."=" (S.Narration_In, Doc.Occurrence) and then Types."=" (S.Spoken_In, Doc.Occurrence);
      Want : Natural := 0;
      Playing : constant Boolean := Narrating and then not Doc.Playing_Shapes.Is_Empty;
      Status : Errors.Code := OK;

      --  Give the elements in Shapes their styles, and what inherits from
      --  them what changed in theirs; keep what each had.
      procedure Take (Shapes : Styles.Shapes.Map) is
         use type Styles.Alignment, Styles.Case_Transform, Styles.Caps_Kind, Styles.Hyphen_Mode, Styles.Computed;
      begin
         for C in Shapes.Iterate loop
            declare
               N : constant Positive := Styles.Shapes.Key (C);
               New_Style : constant Styles.Computed := Styles.Shapes.Element (C);
               Old : constant Styles.Computed := Doc.Info (N).Style;
            begin
               if N <= Doc.Info.Last_Index then
                  if not S.Unshaped.Contains (N) then
                     S.Unshaped.Insert (N, Old);
                  end if;
                  Doc.Info (N).Style := New_Style;
                  for D in N + 1 .. Natural'Min (Doc.Tree (N).Last, Doc.Info.Last_Index) loop
                     if not Shapes.Contains (D) then
                        declare
                           Item : Styles.Computed renames Doc.Info (D).Style;
                           Before : constant Styles.Computed := Item;
                        begin
                           if Item.Size = Old.Size then
                              Item.Size := New_Style.Size;
                           end if;
                           if Item.Leading = Old.Leading then
                              Item.Leading := New_Style.Leading;
                           end if;
                           if Item.Family = Old.Family then
                              Item.Family := New_Style.Family;
                           end if;
                           if Item.Align = Old.Align then
                              Item.Align := New_Style.Align;
                           end if;
                           if Item.Letter_Spacing = Old.Letter_Spacing then
                              Item.Letter_Spacing := New_Style.Letter_Spacing;
                           end if;
                           if Item.Word_Spacing = Old.Word_Spacing then
                              Item.Word_Spacing := New_Style.Word_Spacing;
                           end if;
                           if Item.Transform = Old.Transform then
                              Item.Transform := New_Style.Transform;
                           end if;
                           if Item.Caps = Old.Caps then
                              Item.Caps := New_Style.Caps;
                           end if;
                           if Item.Hyphens = Old.Hyphens then
                              Item.Hyphens := New_Style.Hyphens;
                           end if;
                           if Item /= Before and then not S.Unshaped.Contains (D) then
                              S.Unshaped.Insert (D, Before);
                           end if;
                        end;
                     end if;
                  end loop;
               end if;
            end;
         end loop;
      end Take;

      procedure Restore is
      begin
         for C in S.Unshaped.Iterate loop
            if Styles.Shapes.Key (C) <= Doc.Info.Last_Index then
               Doc.Info (Styles.Shapes.Key (C)).Style := Styles.Shapes.Element (C);
            end if;
         end loop;
         S.Unshaped.Clear;
      end Restore;
   begin
      if not Types."=" (S.Reshaped_In, Doc.Occurrence) then
         --  Another chapter: what it had kept was that one's.
         S.Unshaped.Clear;
         S.Reshaped_For := 0;
         S.Reshaped_Playing := False;
         S.Reshaped_In := Doc.Occurrence;
      end if;
      if Narrating and then not Doc.Active_Shapes.Is_Empty then
         declare
            Fragment : constant String := To_String (S.Narration (S.Narrated).Fragment);
         begin
            Want := (if Fragment = "" then 0 else Documents.Anchor (Doc, Fragment));
            if Fragment = "" then
               for I in 1 .. Doc.Tree.Last_Index loop
                  if not Doc.Tree (I).Is_Text and then Doc.Tree (I).Name = "body" then
                     Want := I;
                     exit;
                  end if;
               end loop;
            end if;
            if not Doc.Active_Shapes.Contains (Want) then
               Want := 0;
            end if;
         end;
      end if;
      if Want = S.Reshaped_For and then Playing = S.Reshaped_Playing then
         return;
      end if;
      Restore;
      if Playing then
         Take (Doc.Playing_Shapes);
      end if;
      if Want /= 0 then
         Take (Doc.Active_Shapes (Want));
      end if;
      Layout.Reflow (Doc, Font, S.Options.Width, S.Height, S.Stop, S.Flow, Status);
      if Status /= OK then
         --  Laid out as the book has it, rather than not at all; not tried
         --  again until what is read changes.
         Restore;
         Layout.Reflow (Doc, Font, S.Options.Width, S.Height, S.Stop, S.Flow, Status);
      end if;
      S.Reshaped_For := Want;
      S.Reshaped_Playing := Playing;
      if S.Spoken_End > 0 and then Types."=" (S.Spoken_In, Doc.Occurrence) then
         S.Page := Layout.Page_At (S.Flow, S.Spoken);
      else
         S.Page := Positive'Min (S.Page, S.Flow.Pages);
      end if;
   end Reshape;

   procedure Clear_Selection (S : in out Session) is
   begin
      S.Selection_Start := 0;
      S.Selection_End := 0;
      S.Extending_Left := False;
      S.Completed.Clear;
   end Clear_Selection;

   procedure Select_Bytes (S : in out Session; First, Last : Natural) is
      Size : constant Natural := Length (S.Doc.Visible);
   begin
      Clear_Selection (S);
      if Natural'Min (Last, Size) > First then
         S.Selection_Start := First;
         S.Selection_End := Natural'Min (Last, Size);
         --  A selection ends at the caret.
         S.Caret := S.Selection_End;
         S.Caret_Chapter := Natural (S.Doc.Occurrence);
      end if;
   end Select_Bytes;

   procedure Set_Caret (S : in out Session; Offset : Natural) is
   begin
      Clear_Selection (S);
      S.Caret := Natural'Min (Offset, Length (S.Doc.Visible));
      S.Caret_Chapter := Natural (S.Doc.Occurrence);
   end Set_Caret;

   procedure Extend_Selection (S : in out Session; Forward : Boolean) is
      Anchor : Natural := (if S.Extending_Left then S.Selection_End else S.Selection_Start);
      Cursor : Natural := (if S.Extending_Left then S.Selection_Start else S.Selection_End);
      Target : Natural := (if Forward then Length (S.Doc.Visible) else 0);
   begin
      if S.Selection_End = 0 and then S.Completed.Is_Empty then
         Anchor := Layout.First_Byte (S.Flow, S.Page);
         Cursor := Anchor;
      end if;
      --  Visual order can reverse inside a line. Walk cluster boundaries in
      --  logical order and keep the stationary end fixed when changing direction.
      for Row of S.Flow.Rows loop
         if Cursor in Row.First .. Row.Limit then
            for I in Row.Start_Glyph .. Row.End_Glyph loop
               declare
                  G : Layout.Glyph renames S.Flow.Items (I);
               begin
                  if Forward and then G.Limit > Cursor then
                     Target := Natural'Min (Target, G.Limit);
                  elsif not Forward and then G.First < Cursor then
                     Target := Natural'Max (Target, G.First);
                  end if;
               end;
            end loop;
         end if;
         if Forward and then Row.Limit > Cursor then
            Target := Natural'Min (Target, Row.Limit);
            exit;
         elsif not Forward and then Row.Limit < Cursor then
            Target := Row.Limit;
         end if;
      end loop;
      S.Extending_Left := Target < Anchor;
      S.Selection_Start := Natural'Min (Anchor, Target);
      S.Selection_End := Natural'Max (Anchor, Target);
      S.Page := Layout.Page_At (S.Flow, (if Target > Anchor then Target - 1 else Target));
   end Extend_Selection;

   procedure Extend_Over (S : in out Session; Font : in out Textrender.Renderer;
                          Forward, Whole, Defer : Boolean; Then_Do : Follow_Up) is
      ID : constant Positive := Positive (S.Doc.Occurrence);
      Next : Integer := ID;
      Anchor : Natural := (if S.Extending_Left then S.Selection_End else S.Selection_Start);
      Cursor : constant Natural := (if S.Extending_Left then S.Selection_Start else S.Selection_End);
      Parts : Segments.Vector;
      Size : Natural := 0;
      Shrink : constant Boolean := not S.Completed.Is_Empty and then
        Forward /= (S.Completed.First_Element.First.Spine < S.Doc.Occurrence);
   begin
      if S.Selection_End = 0 and then S.Completed.Is_Empty then
         Anchor := Here (S).Offset;
      end if;
      if not Whole and then (if Forward then Cursor < Length (S.Doc.Visible) else
                                (if S.Selection_End = 0 then Anchor > 0 else Cursor > 0))
      then
         Extend_Selection (S, Forward);
         return;
      end if;
      if not S.Pub.Spine (ID).Linear then
         return;
      end if;
      loop
         Next := Next + (if Forward then 1 else -1);
         if Next not in 1 .. S.Pub.Spine.Last_Index then
            return;
         end if;
         exit when S.Pub.Spine (Next).Linear;
      end loop;
      Parts := S.Completed;
      if not Shrink then
         declare
            A : constant Natural := (if Forward then Anchor else 0);
            B : constant Natural := (if Forward then Length (S.Doc.Visible) else Anchor);
         begin
            for Part of Parts loop
               Size := Size + Length (Part.Content) + 1;
            end loop;
            if Parts.Last_Index >= 64 or else Size + B - A + 1 > 1_048_576 then
               S.Notice := Too_Large;
               return;
            end if;
            Parts.Append (Segment'(Locations.Capture (S.Doc, A), Locations.Capture (S.Doc, B, Types.Before),
                                   Documents.Own_Text (S.Doc, A, B)));
         end;
      end if;
      Go (S, Font, (Target => (Types.Occurrence_ID (Next), (if Forward then 0 else Natural'Last)),
                    Then_Do => Then_Do, Forward => Forward, Whole => Whole, Shrink => Shrink, Parts => Parts,
                    others => <>), Defer);
   end Extend_Over;

   procedure Extend_Across (S : in out Session; Font : in out Textrender.Renderer;
                            Forward : Boolean; Whole : Boolean := False; Defer : Boolean := False) is
   begin
      Extend_Over (S, Font, Forward, Whole, Defer, Extend);
   end Extend_Across;

   procedure Drag_Page (S : in out Session; Font : in out Textrender.Renderer;
                        Origin : Drag_Origin; Forward : Boolean; Defer : Boolean := False) is
   begin
      if (if Forward then S.Page < S.Flow.Pages else S.Page > 1) then
         Execute (S, Font, (if Forward then Next else Previous));
      else
         if S.Doc.Occurrence = Origin.Spine then
            S.Selection_Start := Origin.First;
            S.Selection_End := Origin.Limit;
            S.Extending_Left := not Forward;
         end if;
         Extend_Over (S, Font, Forward, True, Defer, Drag_Over);
      end if;
   end Drag_Page;

   --  The rest of a move, once the route's chapter is current. Before is where the move started.
   procedure Settle (S : in out Session; Before : Location; R : in out Route) is
      procedure Step (From, Into : in out Trail.Vector) is
      begin
         if not From.Is_Empty and then From.Last_Element = R.Target then
            From.Delete_Last;
         end if;
         Push (Into, Before);
      end Step;
   begin
      if R.Remember then
         Push (S.Past, Before);
         S.Future.Clear;
      end if;
      case R.Then_Do is
         when Plain | Show_Mark => null;
         when Step_Back => Step (S.Past, S.Future);
         when Step_Forward => Step (S.Future, S.Past);
         when Show_Match =>
            S.Match := R.Target.Offset;
            S.Match_End := R.Index;
            S.Wrapped := False;
         when Show_Page => S.Page := R.Index;
         when Extend | Drag_Over =>
            if R.Shrink then
               declare
                  Part : constant Segment := R.Parts.Last_Element;
                  A : constant Integer := Locations.Resolve (S.Doc, Part.First);
                  B : constant Integer := Locations.Resolve (S.Doc, Part.Limit);
               begin
                  if A < 0 or else B < A then
                     S.Notice := Invalid_URI;
                  else
                     S.Selection_Start := A;
                     S.Selection_End := B;
                     S.Extending_Left := R.Forward;
                     R.Parts.Delete_Last;
                  end if;
               end;
            else
               S.Selection_Start := (if R.Forward then 0 else Length (S.Doc.Visible));
               S.Selection_End := S.Selection_Start;
               S.Extending_Left := not R.Forward;
            end if;
            if S.Notice = OK then
               S.Completed.Move (R.Parts);
               if R.Whole and then not R.Shrink then
                  S.Selection_Start := 0;
                  S.Selection_End := Length (S.Doc.Visible);
                  S.Page := (if R.Forward then S.Flow.Pages else 1);
               elsif not R.Whole then
                  Extend_Selection (S, R.Forward);
               end if;
            end if;
            if R.Then_Do = Drag_Over then
               S.Page := (if R.Forward then 1 else S.Flow.Pages);
            end if;
      end case;
   end Settle;

   --  A move whose place could not be found.
   procedure Miss (S : in out Session; R : Route) is
   begin
      if R.Then_Do = Show_Mark and then R.Index in 1 .. S.Marks.Last_Index then
         S.Marks (R.Index).Resolved := False;
         if S.Marks (R.Index).First.Spine /= S.Marks (R.Index).Limit.Spine then
            S.Marks (R.Index).First_Missed := True;
         end if;
      end if;
   end Miss;

   procedure Go (S : in out Session; Font : in out Textrender.Renderer; R : Route; Defer : Boolean) is
      Before : constant Location := Here (S);
      Way : Route := R;
   begin
      S.Notice := OK;
      if Defer and then R.Target.Spine /= S.Doc.Occurrence then
         --  Asking again for the move already on its way, as an edge drag does on every event, keeps it.
         if S.Pending /= Leap or else S.Way.Target /= R.Target or else S.Way.Then_Do /= R.Then_Do then
            S.Way := R;
            S.Pending := Leap;
            S.Queued := True;
         end if;
         return;
      elsif Defer and then S.Pending in Turn | Leap then
         --  This move replaces a chapter change still on its way: its result is dropped when it arrives.
         S.Pending := Idle;
      end if;
      Visit (S, Font, R.Target, To_String (R.Fragment), Logical => R.Logical);
      if S.Notice = OK then
         Settle (S, Before, Way);
      else
         Miss (S, R);
      end if;
   end Go;

   procedure Drag_To (S : in out Session; Origin : Drag_Origin; X, Y : Float; Page : Positive) is
      Hit : constant Natural := Layout.Hit (S.Flow, Page, X, Y);
      A : constant Natural := (if Hit = 0 then Layout.First_Byte (S.Flow, Page) else S.Flow.Items (Hit).First);
      B : constant Natural := (if Hit /= 0 then S.Flow.Items (Hit).Limit
                               elsif Page < S.Flow.Pages then Layout.First_Byte (S.Flow, Page + 1)
                               else Length (S.Doc.Visible));
   begin
      S.Extending_Left := S.Doc.Occurrence < Origin.Spine or else
        (S.Doc.Occurrence = Origin.Spine and then A < Origin.First);
      S.Selection_Start := (if S.Doc.Occurrence < Origin.Spine then A
                            elsif S.Doc.Occurrence > Origin.Spine then 0 else Natural'Min (A, Origin.First));
      S.Selection_End := (if S.Doc.Occurrence > Origin.Spine then B
                          elsif S.Doc.Occurrence < Origin.Spine then Length (S.Doc.Visible)
                          else Natural'Max (B, Origin.Limit));
   end Drag_To;

   function Selected_Text (S : Session) return String is
      Value : Unbounded_String;
      Reverse_Direction : constant Boolean := not S.Completed.Is_Empty and then
        S.Completed.First_Element.First.Spine > S.Doc.Occurrence;
   begin
      if Reverse_Direction then
         Value := Documents.Own_Text (S.Doc, S.Selection_Start, S.Selection_End);
         for Part of reverse S.Completed loop
            Append (Value, ASCII.LF);
            Append (Value, Part.Content);
         end loop;
      else
         for Part of S.Completed loop
            Append (Value, Part.Content);
            Append (Value, ASCII.LF);
         end loop;
         Append (Value, Documents.Own_Text (S.Doc, S.Selection_Start, S.Selection_End));
      end if;
      return To_String (Value);
   end Selected_Text;

   function Selected_HTML (S : Session) return String is
      Value : Unbounded_String;
      Reverse_Direction : constant Boolean := not S.Completed.Is_Empty and then
        S.Completed.First_Element.First.Spine > S.Doc.Occurrence;
      Own : constant Unbounded_String := Documents.Own_HTML (S.Doc, S.Selection_Start, S.Selection_End);
      procedure Part (Content : String) is
         Line : Unbounded_String;
      begin
         for C of String'(Content & ASCII.LF) loop
            if C = ASCII.LF then
               if Length (Line) > 0 then
                  Append (Value, "<p>" & To_String (Line) & "</p>");
               end if;
               Line := Null_Unbounded_String;
            else
               case C is
                  when '&' => Append (Line, "&amp;");
                  when '<' => Append (Line, "&lt;");
                  when '>' => Append (Line, "&gt;");
                  when ASCII.NUL .. Character'Val (31) => null;
                  when others => Append (Line, C);
               end case;
            end if;
         end loop;
      end Part;
   begin
      if Reverse_Direction then
         Append (Value, Own);
         for P of reverse S.Completed loop
            Part (To_String (P.Content));
         end loop;
      else
         for P of S.Completed loop
            Part (To_String (P.Content));
         end loop;
         Append (Value, Own);
      end if;
      return To_String (Value);
   end Selected_HTML;

   function Find (S : in out Session; Font : in out Textrender.Renderer; Query : String;
                  Reverse_Order : Boolean := False) return Boolean
   is
      Origin : constant Positive := Positive (S.Doc.Occurrence);
      Total : constant Natural := S.Pub.Spine.Last_Index;
      Candidate : Documents.Chapter;
      Hit, Fallback, Unused : Search.Span;
      Index : Positive;

      function Show (Value : Search.Span; ID : Types.Occurrence_ID) return Boolean is
      begin
         if ID /= S.Doc.Occurrence then
            Visit (S, Font, (ID, Value.First), Remember => True);
            if S.Notice /= OK then
               return False;
            end if;
         end if;
         S.Match := Value.First;
         S.Match_End := Value.Limit;
         if Value.Limit > 0 then
            S.Page := Layout.Page_At (S.Flow, Value.First);
         end if;
         return Value.Limit > 0;
      end Show;
   begin
      if S.Status /= OK then
         return False;
      end if;
      S.Notice := OK;
      S.Wrapped := False;
      if Query = "" then
         return Show ((0, 0), S.Doc.Occurrence);
      end if;
      Search.Scan (Documents.Searchable (S.Doc), Query, (if Reverse_Order then S.Match else S.Match_End),
                   Reverse_Order, S.Stop, Hit, Fallback, S.Notice, S.Search_Settings);
      if S.Notice /= OK then
         return False;
      elsif Hit.Limit > 0 then
         return Show (Hit, S.Doc.Occurrence);
      end if;
      for Step in 1 .. Total - 1 loop
         Index := (Origin - 1 + (if Reverse_Order then -Step else Step)) mod Total + 1;
         if S.Pub.Spine (Index).Linear then
            Documents.Load (S.Book, S.Pub, Types.Occurrence_ID (Index), S.Stop, Candidate, S.Notice, S.Options,
                            Locked_Text => To_String (S.Locked_Text));
            if S.Notice /= OK then
               return False;
            end if;
            Search.Scan (Documents.Searchable (Candidate), Query, (if Reverse_Order then Natural'Last else 0),
                         Reverse_Order, S.Stop, Hit, Unused, S.Notice, S.Search_Settings);
            if S.Notice /= OK then
               return False;
            elsif Hit.Limit > 0 then
               S.Wrapped := (if Reverse_Order then Index > Origin else Index < Origin);
               return Show (Hit, Candidate.Occurrence);
            end if;
         end if;
      end loop;
      S.Wrapped := Fallback.Limit > 0;
      return Show (Fallback, S.Doc.Occurrence);
   end Find;

   procedure Gather (S : in out Session) is
      Full : exception;
      Doc : Documents.Chapter;
      Hit, Other : Search.Span;
      Held : Limits.Size := 0;

      procedure Record_Hit (Value : Search.Span) is
         Last : Natural := Natural'Min (Length (Doc.Visible), Value.First + 96);
      begin
         if not S.Matches.Is_Empty and then S.Matches.Last_Element.Position = (Doc.Occurrence, Value.First) then
            return;
         elsif S.Matches.Last_Index = 100 then
            raise Full;
         end if;
         while Last < Length (Doc.Visible) and then Character'Pos (Element (Doc.Visible, Last + 1)) in 128 .. 191 loop
            Last := Last - 1;
         end loop;
         --  Each result with its snippet, charged before it is kept: past
         --  what other tabs' results leave, the list ends there.
         Held := Held + Result_Item'Size / 8 + Limits.Size (Last - Value.First);
         if not Budgets.Reserve (S.Matches_Charge, Budgets.Searches, Held) then
            raise Full;
         end if;
         S.Matches.Append (Result_Item'((Doc.Occurrence, Value.First), Value.Limit,
                           Unbounded_Slice (Doc.Visible, Value.First + 1, Last)));
      end Record_Hit;
   begin
      S.Matches.Clear;
      Budgets.Release (S.Matches_Charge);
      S.Truncated := False;
      if S.Query = "" then
         return;
      end if;
      for C of S.Pub.Spine loop
         if C.Linear then
            if C.ID = S.Doc.Occurrence then
               Doc.Occurrence := C.ID;
               Doc.Visible := S.Doc.Visible;
               Doc.Generated := S.Doc.Generated;
            else
               Documents.Load (S.Book, S.Pub, C.ID, S.Stop, Doc, S.Notice, S.Options,
                               Locked_Text => To_String (S.Locked_Text));
               exit when S.Notice /= OK;
            end if;
            Search.Scan (Documents.Searchable (Doc), To_String (S.Query), 0, False, S.Stop, Hit, Other,
                         S.Notice, S.Search_Settings, Record_Hit'Access);
            exit when S.Notice /= OK;
         end if;
      end loop;
      if S.Notice /= OK then
         S.Truncated := True;
      elsif S.Matches.Is_Empty then
         S.Notice := No_Match;
      end if;
   exception
      when Full => S.Truncated := True;
   end Gather;

   procedure Refresh_Hits (S : in out Session) is
      Key : constant String :=
        (if S.Status /= OK or else S.Loading or else S.Query = "" then ""
         else S.Doc.Occurrence'Image & S.Search_Settings'Image & ":" & To_String (S.Query));
      Full : exception;
      procedure Keep (Value : Search.Span) is
      begin
         if S.Hits.Last_Index = Max_Hits then
            raise Full;
         end if;
         S.Hits.Append (Value);
      end Keep;
      Hit, Other : Search.Span;
      Status : Errors.Code;
      Never : Jobs.Cancellation;
   begin
      if Key = To_String (S.For_Hits) then
         return;
      end if;
      S.For_Hits := To_Unbounded_String (Key);
      S.Hits.Clear;
      if Key /= "" then
         Search.Scan (Documents.Searchable (S.Doc), To_String (S.Query), 0, False, Never, Hit, Other, Status,
                      S.Search_Settings, Keep'Access);
      end if;
   exception
      when Full => null;
   end Refresh_Hits;

   function Hit_Over (S : Session; First, Limit : Natural) return Boolean is
      Low : Positive := 1;
      High : Natural := S.Hits.Last_Index;
   begin
      --  The first match ending past First, by halves; it meets the range
      --  when it begins before Limit.
      while Low <= High loop
         declare
            Middle : constant Positive := (Low + High) / 2;
         begin
            if S.Hits (Middle).Limit <= First then
               Low := Middle + 1;
            else
               High := Middle - 1;
            end if;
         end;
      end loop;
      return Low <= S.Hits.Last_Index and then S.Hits (Low).First < Limit;
   end Hit_Over;

   procedure Go_To_Result (S : in out Session; Font : in out Textrender.Renderer; Index : Positive;
                           Defer : Boolean := False) is
   begin
      if Index <= S.Matches.Last_Index then
         Go (S, Font, (Target => S.Matches (Index).Position, Remember => True, Then_Do => Show_Match,
                       Index => S.Matches (Index).Limit, others => <>), Defer);
      end if;
   end Go_To_Result;

   function Book_Page (S : Session) return Natural is
      Index : constant Positive := Positive (S.Doc.Occurrence);
   begin
      if S.Page_Totals.Is_Empty or else not S.Pub.Spine (Index).Linear then
         return 0;
      end if;
      return S.Page_Totals (Index) - S.Flow.Pages + S.Page;
   end Book_Page;

   function At_Book_End (S : Session; Shown : Positive := 1) return Boolean is
     (S.Status = Errors.OK and then not S.Loading
      and then Positive (S.Doc.Occurrence) <= S.Pub.Spine.Last_Index
      and then S.Pub.Spine (Positive (S.Doc.Occurrence)).Linear
      and then Linear_After (S, Natural (S.Doc.Occurrence), True) = 0
      and then S.Page + Shown - 1 >= S.Flow.Pages);

   procedure Go_To_Page (S : in out Session; Font : in out Textrender.Renderer; Page : Natural;
                         Defer : Boolean := False) is
      Previous : Natural := 0;
   begin
      if Page > 0 then
         for I in 1 .. S.Page_Totals.Last_Index loop
            if Page <= S.Page_Totals (I) then
               Go (S, Font, (Target => (Types.Occurrence_ID (I), 0), Remember => True, Then_Do => Show_Page,
                             Index => Page - Previous, others => <>), Defer);
               return;
            end if;
            Previous := S.Page_Totals (I);
         end loop;
      end if;
      S.Notice := Invalid_URI;
   end Go_To_Page;

   --  Count each chapter of the reading order not yet counted, until stopped;
   --  one that cannot be loaded counts as none.
   procedure Count_Book (S : in out Session) is
      Chapter : Documents.Chapter;
      Status : Errors.Code;
   begin
      if S.Word_Counts.Last_Index /= S.Pub.Spine.Last_Index then
         S.Word_Counts.Clear;
         S.Word_Counts.Append (-1, Ada.Containers.Count_Type (S.Pub.Spine.Last_Index));
      end if;
      for I in 1 .. S.Pub.Spine.Last_Index loop
         exit when S.Stop.Requested;
         if S.Word_Counts (I) < 0 and then S.Pub.Spine (I).Linear then
            if I = Natural (S.Doc.Occurrence) then
               S.Word_Counts (I) := Pace.Words (To_String (S.Doc.Visible));
            else
               Documents.Load (S.Book, S.Pub, S.Pub.Spine (I).ID, S.Stop, Chapter, Status, S.Options,
                               Locked_Text => To_String (S.Locked_Text));
               if Status = OK then
                  S.Word_Counts (I) := Pace.Words (To_String (Chapter.Visible));
               elsif Status not in Stopped | Source_Changed then
                  S.Word_Counts (I) := 0;
               end if;
            end if;
         end if;
      end loop;
   end Count_Book;

   function Wants_Words (S : Session) return Boolean is
     (S.Pending = Idle and then not S.Loading and then S.Status = OK
      and then (S.Word_Counts.Last_Index /= S.Pub.Spine.Last_Index
                or else (for some I in 1 .. S.Pub.Spine.Last_Index =>
                           S.Pub.Spine (I).Linear and then S.Word_Counts (I) < 0)));

   function Words_Known (S : Session) return Boolean is
     (S.Word_Counts.Last_Index = S.Pub.Spine.Last_Index
      and then (for all I in 1 .. S.Pub.Spine.Last_Index =>
                  not S.Pub.Spine (I).Linear or else S.Word_Counts (I) >= 0));

   procedure Update_Pace (S : in out Session) is
      Shown : constant Natural := Natural (S.Doc.Occurrence);
   begin
      if Shown = S.Pace_Chapter and then S.Page = S.Pace_Page and then Length (S.Doc.Visible) = S.Pace_Length then
         return;
      end if;
      S.Pace_Chapter := Shown;
      S.Pace_Page := S.Page;
      S.Pace_Length := Length (S.Doc.Visible);
      if S.Flow.Rows.Is_Empty then
         S.Chapter_Left := 0;
         S.Page_Words := 0;
         return;
      end if;
      declare
         From : constant Natural := Natural'Min (Layout.First_Byte (S.Flow, S.Page), S.Pace_Length);
         To : constant Natural :=
           (if S.Page >= S.Flow.Pages then S.Pace_Length
            else Natural'Max (From, Natural'Min (Layout.First_Byte (S.Flow, S.Page + 1), S.Pace_Length)));
      begin
         S.Chapter_Left := Pace.Words (Slice (S.Doc.Visible, From + 1, S.Pace_Length));
         S.Page_Words := Pace.Words (Slice (S.Doc.Visible, From + 1, To));
      end;
   end Update_Pace;

   function Book_Words_Left (S : Session) return Natural is
      Count : Natural := S.Chapter_Left;
   begin
      for I in Natural (S.Doc.Occurrence) + 1 .. S.Pub.Spine.Last_Index loop
         if S.Pub.Spine (I).Linear then
            Count := Count + S.Word_Counts (I);
         end if;
      end loop;
      return Count;
   end Book_Words_Left;

   procedure Measure_Book (S : in out Session; Font : in out Textrender.Renderer) is
      Count : Natural := 0;
      Chapter : Documents.Chapter;
      Model : Layout.Flow;
   begin
      S.Page_Totals.Clear;
      for C of S.Pub.Spine loop
         if S.Stop.Requested then
            S.Notice := Stopped;
            return;
         elsif C.Linear then
            if C.ID = S.Doc.Occurrence then
               Count := Count + S.Flow.Pages;
            else
               Documents.Load (S.Book, S.Pub, C.ID, S.Stop, Chapter, S.Notice, S.Options, True,
                               Locked_Text => To_String (S.Locked_Text));
               if S.Notice /= OK then
                  return;
               end if;
               Layout.Reflow (Chapter, Font, S.Options.Width, S.Height, S.Stop, Model, S.Notice);
               if S.Notice /= OK then
                  return;
               elsif Model.Pages > Natural'Last - Count then
                  S.Notice := Too_Large;
                  return;
               end if;
               Count := Count + Model.Pages;
            end if;
         end if;
         S.Page_Totals.Append (Count);
      end loop;
   end Measure_Book;

   procedure Settle_Kept (S : in out Session) is
      Kept : constant Natural := Natural (S.Farther.Doc.Occurrence);
   begin
      if S.Farther.Flow.Rows.Is_Empty or else S.Farther.Doc.Fixed then
         return;
      elsif Kept = Neighbour (S, False) and then S.Behind.Flow.Rows.Is_Empty then
         S.Behind := S.Farther;
      elsif Kept = Neighbour (S, True) and then S.Ahead.Flow.Rows.Is_Empty then
         S.Ahead := S.Farther;
      end if;
      S.Farther := (others => <>);
   end Settle_Kept;

   function Neighbour (S : Session; Forward : Boolean) return Natural is
      Step : constant Integer := (if Forward then 1 else -1);
      I : Integer := Integer (S.Doc.Occurrence) + Step;
   begin
      while I in 1 .. S.Pub.Spine.Last_Index loop
         if S.Pub.Spine (I).Linear then
            return I;
         end if;
         I := I + Step;
      end loop;
      return 0;
   end Neighbour;

   function Linear_After (S : Session; Index : Natural; Forward : Boolean) return Natural is
      Step : constant Integer := (if Forward then 1 else -1);
      I : Integer := Index + Step;
   begin
      while Index /= 0 and then I in 1 .. S.Pub.Spine.Last_Index loop
         if S.Pub.Spine (I).Linear then
            return I;
         end if;
         I := I + Step;
      end loop;
      return 0;
   end Linear_After;

   function In_Spreads (S : Session; Index : Natural; Landscape : Boolean) return Boolean is
      use Publications;
   begin
      return Index in 1 .. S.Pub.Spine.Last_Index and then S.Pub.Spine (Index).Fixed
        and then (case S.Pub.Spine (Index).Spread is
                     when Spread_None => False,
                     when Spread_Landscape => Landscape,
                     when Spread_Auto | Spread_Both => True);
   end In_Spreads;

   --  The side a spread is read from first: left, or right in a
   --  right-to-left book.
   function First_Side (S : Session) return Publications.Spread_Side is
     (if S.Pub.RTL then Publications.Right_Side else Publications.Left_Side);
   function Second_Side (S : Session) return Publications.Spread_Side is
     (if S.Pub.RTL then Publications.Left_Side else Publications.Right_Side);

   function Spread_Of (S : Session; Index : Natural; Landscape : Boolean) return Spread_Pages is
      use type Publications.Spread_Side;
      I : Natural := Linear_After (S, 0, True);
      Current : Spread_Pages;
   begin
      if I = 0 and then S.Pub.Spine.Last_Index > 0 then
         I := (if S.Pub.Spine (1).Linear then 1 else Linear_After (S, 1, True));
      end if;
      --  Spreads are made in reading order, from the first linear page.
      while I /= 0 loop
         declare
            Next : constant Natural := Linear_After (S, I, True);
         begin
            if not In_Spreads (S, I, Landscape) or else S.Pub.Spine (I).Side = Publications.Center_Side then
               Current := (I, 0, False);
            elsif S.Pub.Spine (I).Side = Second_Side (S) then
               Current := (0, I, True);
            elsif In_Spreads (S, Next, Landscape)
              and then S.Pub.Spine (Next).Side not in Publications.Center_Side | First_Side (S)
            then
               Current := (I, Next, True);
            else
               Current := (I, 0, True);
            end if;
            if Index in Current.First | Current.Second and then Index /= 0 then
               return Current;
            end if;
            I := Linear_After (S, Natural'Max (Current.First, Current.Second), True);
         end;
      end loop;
      return (Index, 0, False);
   end Spread_Of;

   function Alone_Second (S : Session; Index : Natural; Landscape : Boolean) return Boolean is
     (Spread_Of (S, Index, Landscape).First = 0);

   function Partner (S : Session; Index : Natural; Landscape : Boolean) return Natural is
      Pair : constant Spread_Pages := Spread_Of (S, Index, Landscape);
   begin
      return (if Pair.First = Index then Pair.Second else 0);
   end Partner;

   function Facing_Before (S : Session; Index : Natural; Landscape : Boolean) return Natural is
      Pair : constant Spread_Pages := Spread_Of (S, Index, Landscape);
   begin
      return (if Pair.Second = Index then Pair.First else 0);
   end Facing_Before;

   function Spread_Start (S : Session; Index : Natural; Landscape : Boolean) return Natural is
      Pair : constant Spread_Pages := Spread_Of (S, Index, Landscape);
   begin
      return (if Pair.First /= 0 then Pair.First else Index);
   end Spread_Start;

   function Turn_To (S : Session; Forward, Two : Boolean; Landscape : Boolean) return Natural is
      Here_Index : constant Positive := Positive (S.Doc.Occurrence);
      Pair : constant Spread_Pages := (if Two then Spread_Of (S, Here_Index, Landscape) else (Here_Index, 0, False));
      From : constant Natural :=
        (if Forward then Natural'Max (Pair.First, Pair.Second)
         elsif Pair.First /= 0 then Pair.First else Pair.Second);
      Target : constant Natural := Linear_After (S, From, Forward);
   begin
      return (if Two and then Target /= 0 then Spread_Start (S, Target, Landscape) else Target);
   end Turn_To;

   function Holds (S : Session; Index : Natural) return Boolean is
      function Fits (P : Part) return Boolean is
        (Index /= 0 and then Natural (P.Doc.Occurrence) = Index and then not P.Flow.Rows.Is_Empty
         and then P.Options = S.Options and then P.Height = S.Height);
   begin
      return (Index /= 0 and then Natural (S.Doc.Occurrence) = Index and then not S.Flow.Rows.Is_Empty)
        or else Fits (S.Ahead) or else Fits (S.Behind) or else Fits (S.Farther);
   end Holds;

   function Ready (S : Session; Forward : Boolean) return Boolean is
      N : constant Natural := Neighbour (S, Forward);
      function Fits (P : Part) return Boolean is
        (N /= 0 and then Natural (P.Doc.Occurrence) = N and then not P.Flow.Rows.Is_Empty
         and then P.Options = S.Options and then P.Height = S.Height);
   begin
      return (if Forward then Fits (S.Ahead) else Fits (S.Behind));
   end Ready;

   procedure Adopt (S : in out Session; Forward : Boolean) is
      Left : Part;
   begin
      Left.Doc := S.Doc;
      Move (Left.Flow, S.Flow);
      Left.Options := S.Options;
      Left.Height := S.Height;
      if Forward then
         S.Doc := S.Ahead.Doc;
         Move (S.Flow, S.Ahead.Flow);
         S.Ahead := (others => <>);
         S.Behind.Doc := Left.Doc;
         Move (S.Behind.Flow, Left.Flow);
         S.Behind.Options := Left.Options;
         S.Behind.Height := Left.Height;
         S.Page := 1;
      else
         S.Doc := S.Behind.Doc;
         Move (S.Flow, S.Behind.Flow);
         S.Behind := (others => <>);
         S.Ahead.Doc := Left.Doc;
         Move (S.Ahead.Flow, Left.Flow);
         S.Ahead.Options := Left.Options;
         S.Ahead.Height := Left.Height;
         S.Page := S.Flow.Pages;
      end if;
      S.Farther := (others => <>);
      S.Match := 0;
      S.Match_End := 0;
      Clear_Selection (S);
      Resolve_Marks (S);
   end Adopt;

   procedure Look_Around (S : in out Session; Forward : Boolean) is
      N : constant Natural := Neighbour (S, Forward);
      --  Laid out, or failed, for these options already.
      function Tried (P : Part) return Boolean is
        (Natural (P.Doc.Occurrence) = N and then P.Options = S.Options and then P.Height = S.Height);
   begin
      if N /= 0 and then S.Pending = Idle and then not (if Forward then Tried (S.Ahead) else Tried (S.Behind)) then
         S.Destination := (Types.Occurrence_ID (N), 0);
         S.Pending := Look_Around;
      end if;
   end Look_Around;

   procedure Start_Work (S, Candidate : in out Session) is
   begin
      Candidate.Request := S.Request;
      Candidate.Origin := Here (S);
      Candidate.Destination := S.Destination;
      Candidate.Way := (S.Way with delta Parts => Segments.Empty_Vector);
      Candidate.Target_Options := S.Target_Options;
      Candidate.Pending := S.Pending;
      Candidate.Pub := S.Pub;
      Candidate.Options := S.Options;
      Candidate.Locked_Text := S.Locked_Text;
      Candidate.Doc.Occurrence := S.Doc.Occurrence;
      Candidate.Doc.Visible := S.Doc.Visible;
      Candidate.Doc.Generated := S.Doc.Generated;
      Candidate.Flow.Pages := S.Flow.Pages;
      Candidate.Height := S.Height;
      Candidate.Target_Width := S.Target_Width;
      Candidate.Target_Height := S.Target_Height;
      Candidate.Target_Area := S.Target_Area;
      Candidate.Search_Settings := S.Search_Settings;
      Candidate.Query := S.Query;
      Candidate.Backwards := S.Backwards;
      Candidate.Match := S.Match;
      Candidate.Match_End := S.Match_End;
      Candidate.Notes_Wanted := S.Notes_Wanted;
      Candidate.Large_Wanted := S.Large_Wanted;
      Candidate.Media_Wanted := S.Media_Wanted;
      Candidate.Track_Wanted := S.Track_Wanted;
      Candidate.Chapters_Wanted := S.Chapters_Wanted;
      Candidate.Descriptions_Wanted := S.Descriptions_Wanted;
      Candidate.Chapters_Data := Null_Unbounded_String;
      Candidate.Descriptions_Data := Null_Unbounded_String;
      Candidate.Media_File := Null_Unbounded_String;
      Candidate.Track_Data := Null_Unbounded_String;
      Candidate.Word_Counts := S.Word_Counts;
      Candidate.Words_Generation := S.Words_Generation;
      Containers.Move (S.Book, Candidate.Book);
   end Start_Work;

   procedure Process (Candidate : in out Session; Font : in out Textrender.Renderer) is
      Found : Boolean;
   begin
      case Candidate.Pending is
         when Turn | Look_Around =>
            Visit (Candidate, Font, Candidate.Destination, Reload => True);
         when Leap =>
            Visit (Candidate, Font, Candidate.Way.Target, To_String (Candidate.Way.Fragment), Reload => True,
                   Logical => Candidate.Way.Logical);
         when Restyle =>
            Candidate.Options := Candidate.Target_Options;
            Candidate.Options.Width := Candidate.Target_Width;
            Candidate.Options.Height := Candidate.Target_Height;
            Candidate.Options.Area := Candidate.Target_Area;
            Candidate.Height := Candidate.Target_Height;
            Visit (Candidate, Font, Candidate.Origin, Reload => True);
         when Count_Pages => Measure_Book (Candidate, Font);
         when Look_Note => Load_Notes (Candidate, Candidate.Notes_Wanted);
         when Count_Words => Count_Book (Candidate);
         when Load_Media =>
            --  Copied here, not on the window's task: the file can be large.
            Containers.Copy_Out (Candidate.Book, To_String (Candidate.Media_Wanted), Candidate.Stop,
                                 Candidate.Media_File, Candidate.Media_Status);
            declare
               procedure Read_Track (Wanted : Unbounded_String; Into : out Unbounded_String) is
               begin
                  Into := Null_Unbounded_String;
                  if Candidate.Media_Status = OK and then Length (Wanted) > 0 then
                     declare
                        Data : constant Containers.Resource :=
                          Containers.Read (Candidate.Book, To_String (Wanted), Candidate.Stop, 1_048_576);
                     begin
                        if Data.Status = OK then
                           Into := Data.Data;
                        end if;
                     end;
                  end if;
               end Read_Track;
            begin
               Read_Track (Candidate.Track_Wanted, Candidate.Track_Data);
               Read_Track (Candidate.Chapters_Wanted, Candidate.Chapters_Data);
               Read_Track (Candidate.Descriptions_Wanted, Candidate.Descriptions_Data);
            end;
            if Candidate.Stop.Requested then
               Containers.Remove_Media (To_String (Candidate.Media_File));
               Candidate.Media_File := Null_Unbounded_String;
            end if;
         when Look_Picture =>
            declare
               Code : Errors.Code;
            begin
               Media.Decode (Candidate.Book, To_String (Candidate.Large_Wanted), Candidate.Stop, Candidate.Large, Code,
                             Viewer_Side);
               if Code /= OK then
                  Candidate.Large := (others => <>);
               end if;
            end;
         when List_Matches => Gather (Candidate);
         when Look_Up =>
            Found := Find (Candidate, Font, To_String (Candidate.Query), Candidate.Backwards);
            if not Found and then Candidate.Notice = OK then
               Candidate.Notice := No_Match;
            end if;
         when Paginate =>
            Candidate.Options.Width := Candidate.Target_Width;
            Candidate.Options.Height := Candidate.Target_Height;
            Candidate.Options.Area := Candidate.Target_Area;
            Candidate.Height := Candidate.Target_Height;
            Visit (Candidate, Font, Candidate.Origin, Reload => True);
         when Idle => null;
      end case;
   end Process;

   procedure Collect (S, Candidate : in out Session) is
   begin
      Containers.Move (Candidate.Book, S.Book);
      if Candidate.Pending = Count_Words then
         --  The chapters counted, kept though the count was stopped: the
         --  count began from these, so it holds them and more.
         if Candidate.Words_Generation = S.Words_Generation and then S.Request = Candidate.Request
           and then Candidate.Word_Counts.Last_Index = S.Pub.Spine.Last_Index
         then
            S.Word_Counts.Move (Candidate.Word_Counts);
         end if;
         if S.Pending = Count_Words then
            S.Pending := Idle;
         end if;
         return;
      end if;
      if Candidate.Stop.Requested or else S.Pending /= Candidate.Pending or else S.Request /= Candidate.Request then
         --  A copy no one takes is removed.
         Containers.Remove_Media (To_String (Candidate.Media_File));
         Candidate.Media_File := Null_Unbounded_String;
         return;
      end if;
      S.Pending := Idle;
      if Candidate.Pending = Look_Picture then
         --  A picture that cannot be decoded again keeps the page's size.
         if S.Large_Wanted = Candidate.Large_Wanted and then Candidate.Large.Width > 0 then
            S.Large := Candidate.Large;
         end if;
         Candidate.Large := (others => <>);
         return;
      elsif Candidate.Pending = Load_Media then
         Containers.Remove_Media (To_String (S.Media_File));
         S.Media_For := Candidate.Media_Wanted;
         S.Media_File := Candidate.Media_File;
         S.Track_Data := Candidate.Track_Data;
         S.Chapters_Data := Candidate.Chapters_Data;
         S.Descriptions_Data := Candidate.Descriptions_Data;
         S.Media_Status := Candidate.Media_Status;
         Candidate.Media_File := Null_Unbounded_String;
         Candidate.Track_Data := Null_Unbounded_String;
         Candidate.Chapters_Data := Null_Unbounded_String;
         Candidate.Descriptions_Data := Null_Unbounded_String;
         return;
      elsif Candidate.Pending = Look_Note then
         --  Notes that cannot be built are not shown; the link is followed.
         S.Notes := Candidate.Notes;
         S.Notes_Path := Candidate.Notes_Path;
         return;
      elsif Candidate.Pending = Look_Around then
         --  A neighbour that cannot be read is simply not shown ahead; moving
         --  to it reports why.
         if Candidate.Options = S.Options and then Candidate.Height = S.Height then
            declare
               Failed : constant Boolean := Candidate.Status /= OK or else Candidate.Notice /= OK;
               Spine : constant Natural := Natural (Candidate.Destination.Spine);
               --  A failure is recorded as an empty part, so it is not tried again at these options.
               procedure Fill (P : in out Part) is
               begin
                  if Failed then
                     P := (others => <>);
                     P.Doc.Occurrence := Candidate.Destination.Spine;
                  else
                     P.Doc := Candidate.Doc;
                     Move (P.Flow, Candidate.Flow);
                  end if;
                  P.Options := Candidate.Options;
                  P.Height := Candidate.Height;
               end Fill;
            begin
               if Spine = Neighbour (S, True) then
                  Fill (S.Ahead);
               elsif Spine = Neighbour (S, False) then
                  Fill (S.Behind);
               end if;
            end;
         end if;
         return;
      end if;
      S.Notice := (if Candidate.Status /= OK then Candidate.Status else Candidate.Notice);
      if Candidate.Pending = Count_Pages then
         if S.Notice = OK and then Candidate.Page_Totals.Last_Index = S.Pub.Spine.Last_Index then
            S.Page_Totals.Move (Candidate.Page_Totals);
         end if;
         return;
      elsif Candidate.Pending = List_Matches then
         S.Matches.Move (Candidate.Matches);
         S.Matches_Charge := Candidate.Matches_Charge;
         Budgets.Release (Candidate.Matches_Charge);
         S.Truncated := Candidate.Truncated;
         S.Wrapped := False;
         return;
      elsif Candidate.Pending = Look_Up then
         S.Wrapped := Candidate.Wrapped;
      end if;
      if S.Notice = No_Match then
         S.Match := 0;
         S.Match_End := 0;
      elsif S.Notice = OK then
         if Candidate.Doc.Occurrence /= S.Doc.Occurrence and then Candidate.Pending not in Turn | Leap then
            Push (S.Past, Candidate.Origin);
            S.Future.Clear;
         end if;
         if Candidate.Pending in Paginate | Restyle | Turn | Leap
           or else Candidate.Doc.Occurrence /= S.Doc.Occurrence
         then
            if Candidate.Pending in Paginate | Restyle then
               S.Page_Totals.Clear;
            end if;
            if S.Doc.Visible /= Candidate.Doc.Visible or else S.Doc.Occurrence /= Candidate.Doc.Occurrence then
               Clear_Selection (S);
            end if;
            --  A turn into a chapter next to one laid out keeps that one
            --  beside it, for the page turned from to slide away; between
            --  spreads of fixed pages, the page facing it in the old spread
            --  too.
            if Candidate.Pending = Turn and then not S.Flow.Rows.Is_Empty then
               declare
                  Before : constant Natural := Neighbour (Candidate, False);
                  After : constant Natural := Neighbour (Candidate, True);
                  Pool : array (1 .. 4) of Part;
                  Fresh : array (1 .. 4) of Boolean := [others => False];
                  New_Ahead, New_Behind, New_Farther : Part;
                  function Fits (P : Part) return Boolean is
                    (not P.Flow.Rows.Is_Empty and then P.Options = Candidate.Options
                     and then P.Height = Candidate.Height);
               begin
                  Pool (1).Doc := S.Doc;
                  Move (Pool (1).Flow, S.Flow);
                  Pool (1).Options := S.Options;
                  Pool (1).Height := S.Height;
                  Pool (2) := S.Ahead;
                  Pool (3) := S.Behind;
                  Pool (4) := S.Farther;
                  for I in Pool'Range loop
                     Fresh (I) := Fits (Pool (I));
                  end loop;
                  for I in Pool'Range loop
                     if Fresh (I) then
                        declare
                           At_Index : constant Natural := Natural (Pool (I).Doc.Occurrence);
                        begin
                           if At_Index = Before then
                              New_Behind := Pool (I);
                           elsif At_Index = After then
                              New_Ahead := Pool (I);
                           elsif Pool (I).Doc.Fixed
                             and then (At_Index = Linear_After (Candidate, Before, False)
                                       or else At_Index = Linear_After (Candidate, After, True))
                           then
                              New_Farther := Pool (I);
                           end if;
                        end;
                     end if;
                  end loop;
                  S.Ahead := New_Ahead;
                  S.Behind := New_Behind;
                  S.Farther := New_Farther;
               end;
            elsif Candidate.Pending not in Paginate | Restyle and then not S.Flow.Rows.Is_Empty
              and then Candidate.Doc.Occurrence /= S.Doc.Occurrence
              and then S.Options = Candidate.Options and then S.Height = Candidate.Height
            then
               --  A jump to another chapter keeps the one left in Farther,
               --  for its page to slide away.
               S.Farther := (others => <>);
               S.Farther.Doc := S.Doc;
               Move (S.Farther.Flow, S.Flow);
               S.Farther.Options := S.Options;
               S.Farther.Height := S.Height;
            else
               S.Farther := (others => <>);
            end if;
            S.Doc := Candidate.Doc;
            Resolve_Marks (S);
            S.Flow.Items.Move (Candidate.Flow.Items);
            S.Flow.Rows.Move (Candidate.Flow.Rows);
            S.Flow.Decorations.Move (Candidate.Flow.Decorations);
            S.Flow.Pages := Candidate.Flow.Pages;
            S.Flow.Reservation := Candidate.Flow.Reservation;
            S.Options := Candidate.Options;
            S.Height := Candidate.Height;
            S.Page := Candidate.Page;
         elsif Candidate.Match_End > 0 then
            S.Page := Layout.Page_At (S.Flow, Candidate.Match);
         end if;
         S.Match := Candidate.Match;
         S.Match_End := Candidate.Match_End;
         if Candidate.Pending = Leap then
            --  S.Way is still this move's route: a newer one would have cancelled it.
            Settle (S, Candidate.Origin, S.Way);
         end if;
      elsif Candidate.Pending = Leap then
         Miss (S, S.Way);
      end if;
   end Collect;
end Books.Reader;
