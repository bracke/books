with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Books.Files;
with Books.Errors;
with Guikit.Utf8;
with Hostkit.Host;
with Hostkit.Resources;
with Messages.Program_Locale;
with Messages.Runtime;
with Messages.Arguments;
with Messages.Result;
with I18N.Data_Store;

package body Books.Localization is
   function Catalog_Path return String is
     (Hostkit.Resources.Beside_Executable ("share/catalogs/books.catalog"));
   Catalog : Messages.Runtime.Instance;
   Current : Language := Automatic;
   Loaded : Boolean := False;
   Detected : constant String := Messages.Program_Locale.Detected (Hostkit.Host.Native_Locale);

   procedure Select_Language (Value : Language) is
   begin
      Current := Value;
   end Select_Language;

   function Text (Key : String) return String is
   begin
      return Text (Key, "", "");
   end Text;

   function Text (Key, First, First_Value : String; Second, Second_Value : String := "") return String is
      use type Messages.Result.Render_Status;
      Args : Messages.Arguments.Arguments;
      Locale : constant String := Locale_Code;
   begin
      if First /= "" then
         Messages.Arguments.Set (Args, First, First_Value);
      end if;
      if Second /= "" then
         Messages.Arguments.Set (Args, Second, Second_Value);
      end if;
      if not Loaded then
         Messages.Runtime.Initialize (Catalog, Catalog_Path);
         Loaded := True;
      end if;
      declare
         Result : constant Messages.Result.Render_Result :=
           Messages.Runtime.Render (Item => Catalog, Locale => Locale, Key => Key, Arguments => Args);
      begin
         return (if Result.Status = Messages.Result.Success then Messages.Result.Output_Text (Result.Text) else Key);
      end;
   end Text;

   function Tag (Value : Language) return String is
     (case Value is
         when Automatic => "",
         when English => "en",
         when German => "de",
         when Danish => "da",
         when Swedish => "sv",
         when Norwegian => "nb",
         when Finnish => "fi",
         when Dutch => "nl",
         when French => "fr",
         when Spanish => "es",
         when Italian => "it",
         when Portuguese => "pt",
         when Arabic => "ar",
         when Persian => "fa",
         when Hebrew => "he",
         when Urdu => "ur",
         when Yiddish => "yi");

   function Locale_Code return String is (if Current = Automatic then Detected else Tag (Current));

   function Right_To_Left return Boolean is
      Code : constant String := Locale_Code;
      Dash : Natural := Code'Last;
   begin
      for I in Code'Range loop
         if Code (I) in '-' | '_' then
            Dash := I - 1;
            exit;
         end if;
      end loop;
      return Ada.Characters.Handling.To_Lower (Code (Code'First .. Dash)) in "ar" | "fa" | "he" | "iw" | "ur" | "yi";
   end Right_To_Left;

   function Complete return Boolean is
      use Ada.Strings.Fixed;
      function Validate (Data : String) return Boolean is
         Keys : constant String :=
           "help scope title actions welcome open find chapter page empty contents landmarks pages loading "
           & "results partial wrapped unsaved information web enlarge folder "
           & "menu.GO_PAGE goto book_page commands tool.MENU_BUTTON recovered "
           & "locale.AUTOMATIC locale.ENGLISH locale.GERMAN locale.DANISH locale.SWEDISH locale.NORWEGIAN "
           & "locale.FINNISH locale.DUTCH locale.FRENCH locale.SPANISH locale.ITALIAN locale.PORTUGUESE "
           & "locale.ARABIC locale.PERSIAN locale.HEBREW locale.URDU locale.YIDDISH "
           & "menu.OPEN_BOOK menu.RECENT_BOOKS menu.CLOSE_TAB menu.NEXT_TAB "
           & "menu.CLOSE_OTHER_TABS menu.CLOSE_TABS_RIGHT menu.TAB_TO_WINDOW menu.REOPEN_TAB "
           & "menu.EXPORT_JSON menu.EXPORT_MD "
           & "tabs.new tabs.close tabs.list tabs.earlier tabs.later "
           & "menu.COPY_TEXT menu.COPY_FORMATTED menu.SELECT_ALL "
           & "menu.FIND menu.PREVIOUS_HIT menu.NEXT_HIT menu.BOOKMARK menu.HIGHLIGHT menu.ADD_NOTE "
           & "menu.ANNOTATIONS menu.CONTENTS menu.INFORMATION menu.PREVIOUS_CHAPTER menu.NEXT_CHAPTER menu.BACK "
           & "menu.FORWARD menu.ENLARGE menu.REDUCE menu.RESET_SIZE menu.STYLES menu.DEFAULTS menu.LAYOUT "
           & "menu.COLORS menu.FOCUS menu.FULLSCREEN menu.LOCALE menu.RESET_BOOK menu.QUIT "
           & "note json markdown overwrite reset recent marks bookmark working exact_case any_case exact_marks "
           & "any_marks ink.GOLD ink.GREEN ink.BLUE ink.PURPLE tool.OPEN_FILE tool.TABLE_OF_CONTENTS tool.PREV "
           & "tool.NEXT tool.FIND_TEXT tool.MARK tool.NOTES_LIST tool.PAGE_MODE tool.THEME tool.FULLSCREEN ";
         Start : Positive := 1;
         function Present (Key : String) return Boolean is
            function Defined (Locale : String) return Boolean is
               Prefix : constant String := ASCII.LF & Locale & "." & Key & " = ";
               At_Key : constant Natural := Index (Data, Prefix);
               First : constant Positive := At_Key + Prefix'Length;
            begin
               return At_Key > 0 and then First <= Data'Last and then Data (First) > ' '
                 and then Index (Data, Prefix, Ada.Strings.Backward) = At_Key;
            end Defined;
         begin
            return (for all L in English .. Language'Last => Defined (Tag (L))) and then Text (Key) /= Key;
         end Present;
      begin
         if not Guikit.Utf8.Is_Valid (Data) then
            return False;
         end if;
         for I in Keys'Range loop
            if Keys (I) = ' ' then
               if not Present (Keys (Start .. I - 1)) then
                  return False;
               end if;
               Start := I + 1;
            end if;
         end loop;
         return (for all C in Errors.Code => Present (Errors.Key (C)));
      end Validate;
   begin
      return Validate (ASCII.LF & Ada.Strings.Unbounded.To_String (Files.Read (Catalog_Path)));
   exception
      when others => return False;
   end Complete;
begin
   I18N.Data_Store.Configure_Data_Dir (Hostkit.Resources.Beside_Executable ("share/i18n"));
end Books.Localization;
