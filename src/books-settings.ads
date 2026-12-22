with Ada.Containers.Indefinite_Vectors;
with Books.Files;
with Books.Localization;
with Guikit.Draw;

package Books.Settings is
   type Action is (Unassigned, Open_Book, Recent_Books, Close_Tab, Next_Tab, Export_JSON, Export_MD,
                   Copy_Text, Find, Previous_Hit, Next_Hit, Bookmark, Highlight, Add_Note, Annotations,
                   Contents, Information, Previous_Chapter, Next_Chapter, Go_Page, Back, Forward, Enlarge, Reduce,
                   Reset_Size, Styles, Defaults, Layout, Colors, Focus, Fullscreen, Locale, Reset_Book, Quit);
   subtype Menu_Item is Action range Open_Book .. Quit;
   type Shortcuts is array (1 .. 9) of Action;
   package Paths is new Ada.Containers.Indefinite_Vectors (Positive, String);
   type Config is record
      Width : Positive range 320 .. 16384 := 1024;
      Height : Positive range 240 .. 16384 := 768;
      Theme : Guikit.Draw.Theme_Kind := Guikit.Draw.Theme_Light;
      Mode : Natural range 0 .. 2 := 0;
      Margin : Natural range 8 .. 140 := 36;
      Column : Positive range 320 .. 1400 := 820;
      Base_Size : Positive range 8 .. 72 := 18;
      Publisher : Boolean := True;
      Locale : Localization.Language := Localization.Automatic;
      Bindings : Shortcuts := [others => Unassigned];
      Recovered : Boolean := False;
      Recent : Paths.Vector;
      Writable : Boolean := True;
   end record;
   procedure Remember (Value : in out Config; Path : String);
   function Load (Store : Files.Owner; Value : out Config) return Boolean;
   function Save (Store : Files.Owner; Value : Config) return Boolean;
end Books.Settings;
