package body Books.Rendering.Icons is

   L : constant Character := ASCII.LF;

   function Definition (Action : Tool) return String is
     (case Action is
      when Open_File =>
         "books-icon-v1" & L & "name=toolbar-open" & L & "grid=64" & L & "rect=10,16,16,5,border" & L &
         "tri=24,16,29,16,34,27,border" & L & "tri=24,16,34,27,29,27,border" & L & "rect=32,22,22,5,border" & L &
         "rect=10,16,5,34,border" & L & "rect=10,45,44,5,border" & L & "rect=49,22,5,28,border" & L &
         "rect=10,27,44,4,border" & L,
      when Table_Of_Contents =>
         "books-icon-v1" & L & "name=toolbar-contents" & L & "grid=64" & L & "rect=12,16,6,6,border" & L &
         "rect=23,17,29,4,border" & L & "rect=12,29,6,6,border" & L & "rect=23,30,29,4,border" & L &
         "rect=12,42,6,6,border" & L & "rect=23,43,29,4,border" & L,
      when Prev =>
         "books-icon-v1" & L & "name=toolbar-previous" & L & "grid=64" & L & "rect=14,29,40,6,border" & L &
         "tri=10,32,26,16,30,20,border" & L & "tri=10,32,30,20,14,36,border" & L &
         "tri=10,32,26,48,30,44,border" & L & "tri=10,32,30,44,14,28,border" & L,
      when Next =>
         "books-icon-v1" & L & "name=toolbar-next" & L & "grid=64" & L & "rect=10,29,40,6,border" & L &
         "tri=54,32,38,16,34,20,border" & L & "tri=54,32,34,20,50,36,border" & L &
         "tri=54,32,38,48,34,44,border" & L & "tri=54,32,34,44,50,28,border" & L,
      when Find_Text =>
         "books-icon-v1" & L & "name=toolbar-find" & L & "grid=64" & L & "rect=25,12,4,4,border" & L &
         "tri=43,27,42,31,38,30,border" & L & "tri=43,27,38,30,38,27,border" & L &
         "tri=42,31,41,35,37,32,border" & L & "tri=42,31,37,32,38,30,border" & L &
         "tri=41,35,38,38,35,35,border" & L & "tri=41,35,35,35,37,32,border" & L &
         "tri=38,38,35,41,32,37,border" & L & "tri=38,38,32,37,35,35,border" & L &
         "tri=35,41,31,42,30,38,border" & L & "tri=35,41,30,38,32,37,border" & L &
         "tri=31,42,27,43,27,38,border" & L & "tri=31,42,27,38,30,38,border" & L &
         "tri=27,43,23,42,24,38,border" & L & "tri=27,43,24,38,27,38,border" & L &
         "tri=23,42,19,41,22,37,border" & L & "tri=23,42,22,37,24,38,border" & L &
         "tri=19,41,16,38,19,35,border" & L & "tri=19,41,19,35,22,37,border" & L &
         "tri=16,38,13,35,17,32,border" & L & "tri=16,38,17,32,19,35,border" & L &
         "tri=13,35,12,31,16,30,border" & L & "tri=13,35,16,30,17,32,border" & L &
         "tri=12,31,11,27,16,27,border" & L & "tri=12,31,16,27,16,30,border" & L &
         "tri=11,27,12,23,16,24,border" & L & "tri=11,27,16,24,16,27,border" & L &
         "tri=12,23,13,19,17,22,border" & L & "tri=12,23,17,22,16,24,border" & L &
         "tri=13,19,16,16,19,19,border" & L & "tri=13,19,19,19,17,22,border" & L &
         "tri=16,16,19,13,21,17,border" & L & "tri=16,16,21,17,19,19,border" & L &
         "tri=19,13,23,12,24,16,border" & L & "tri=19,13,24,16,21,17,border" & L &
         "tri=23,12,27,11,27,16,border" & L & "tri=23,12,27,16,24,16,border" & L &
         "tri=27,11,31,12,30,16,border" & L & "tri=27,11,30,16,27,16,border" & L &
         "tri=31,12,35,13,32,17,border" & L & "tri=31,12,32,17,30,16,border" & L &
         "tri=35,13,38,16,35,19,border" & L & "tri=35,13,35,19,32,17,border" & L &
         "tri=38,16,41,19,37,21,border" & L & "tri=38,16,37,21,35,19,border" & L &
         "tri=41,19,42,23,38,24,border" & L & "tri=41,19,38,24,37,21,border" & L &
         "tri=42,23,43,27,38,27,border" & L & "tri=42,23,38,27,38,24,border" & L &
         "tri=36,40,40,36,54,50,border" & L & "tri=36,40,54,50,50,54,border" & L,
      when Mark =>
         "books-icon-v1" & L & "name=toolbar-bookmark" & L & "grid=64" & L & "rect=18,10,28,30,border" & L &
         "tri=18,40,32,40,18,54,border" & L & "tri=32,40,46,40,46,54,border" & L,
      when Notes_List =>
         "books-icon-v1" & L & "name=toolbar-notes" & L & "grid=64" & L & "rect=28,32,4,4,border" & L &
         "tri=14,42,38,18,46,26,border" & L & "tri=14,42,46,26,22,50,border" & L &
         "tri=14,42,22,50,10,54,border" & L & "tri=41,15,46,10,54,18,border" & L &
         "tri=41,15,54,18,49,23,border" & L,
      when Page_Mode =>
         "books-icon-v1" & L & "name=toolbar-view" & L & "grid=64" & L & "rect=8,14,22,4,border" & L &
         "rect=8,14,4,36,border" & L & "rect=8,46,22,4,border" & L & "rect=26,14,4,36,border" & L &
         "rect=34,14,22,4,border" & L & "rect=34,14,4,36,border" & L & "rect=34,46,22,4,border" & L &
         "rect=52,14,4,36,border" & L,
      when Theme =>
         "books-icon-v1" & L & "name=toolbar-theme" & L & "grid=64" & L & "rect=30,12,4,4,border" & L &
         "tri=53,32,52,37,47,36,border" & L & "tri=53,32,47,36,48,32,border" & L &
         "tri=52,37,50,42,46,40,border" & L & "tri=52,37,46,40,47,36,border" & L &
         "tri=50,42,47,47,43,43,border" & L & "tri=50,42,43,43,46,40,border" & L &
         "tri=47,47,42,50,40,46,border" & L & "tri=47,47,40,46,43,43,border" & L &
         "tri=42,50,37,52,36,47,border" & L & "tri=42,50,36,47,40,46,border" & L &
         "tri=37,52,32,53,32,48,border" & L & "tri=37,52,32,48,36,47,border" & L &
         "tri=32,53,27,52,28,47,border" & L & "tri=32,53,28,47,32,48,border" & L &
         "tri=27,52,22,50,24,46,border" & L & "tri=27,52,24,46,28,47,border" & L &
         "tri=22,50,17,47,21,43,border" & L & "tri=22,50,21,43,24,46,border" & L &
         "tri=17,47,14,42,18,40,border" & L & "tri=17,47,18,40,21,43,border" & L &
         "tri=14,42,12,37,17,36,border" & L & "tri=14,42,17,36,18,40,border" & L &
         "tri=12,37,11,32,16,32,border" & L & "tri=12,37,16,32,17,36,border" & L &
         "tri=11,32,12,27,17,28,border" & L & "tri=11,32,17,28,16,32,border" & L &
         "tri=12,27,14,22,18,24,border" & L & "tri=12,27,18,24,17,28,border" & L &
         "tri=14,22,17,17,21,21,border" & L & "tri=14,22,21,21,18,24,border" & L &
         "tri=17,17,21,14,24,18,border" & L & "tri=17,17,24,18,21,21,border" & L &
         "tri=21,14,27,12,28,17,border" & L & "tri=21,14,28,17,24,18,border" & L &
         "tri=27,12,32,11,32,16,border" & L & "tri=27,12,32,16,28,17,border" & L &
         "tri=32,11,37,12,36,17,border" & L & "tri=32,11,36,17,32,16,border" & L &
         "tri=37,12,42,14,40,18,border" & L & "tri=37,12,40,18,36,17,border" & L &
         "tri=42,14,47,17,43,21,border" & L & "tri=42,14,43,21,40,18,border" & L &
         "tri=47,17,50,21,46,24,border" & L & "tri=47,17,46,24,43,21,border" & L &
         "tri=50,21,52,27,47,28,border" & L & "tri=50,21,47,28,46,24,border" & L &
         "tri=52,27,53,32,48,32,border" & L & "tri=52,27,48,32,47,28,border" & L &
         "tri=32,32,32,48,28,47,border" & L & "tri=32,32,28,47,24,46,border" & L &
         "tri=32,32,24,46,21,43,border" & L & "tri=32,32,21,43,18,40,border" & L &
         "tri=32,32,18,40,17,36,border" & L & "tri=32,32,17,36,16,32,border" & L &
         "tri=32,32,16,32,17,28,border" & L & "tri=32,32,17,28,18,24,border" & L &
         "tri=32,32,18,24,21,21,border" & L & "tri=32,32,21,21,24,18,border" & L &
         "tri=32,32,24,18,28,17,border" & L & "tri=32,32,28,17,32,16,border" & L,
      when Fullscreen =>
         "books-icon-v1" & L & "name=toolbar-full-screen" & L & "grid=64" & L & "rect=12,12,14,5,border" & L &
         "rect=12,12,5,14,border" & L & "rect=38,12,14,5,border" & L & "rect=47,12,5,14,border" & L &
         "rect=12,47,14,5,border" & L & "rect=12,38,5,14,border" & L & "rect=38,47,14,5,border" & L &
         "rect=47,38,5,14,border" & L,
      when Menu_Button =>
         "books-icon-v1" & L & "name=toolbar-menu" & L & "grid=64" & L & "rect=12,16,40,5,border" & L &
         "rect=12,29,40,5,border" & L & "rect=12,42,40,5,border" & L);

   Parsed : array (Tool) of Guikit.Draw.Icon_Asset;
   Done : array (Tool) of Boolean := [others => False];

   function Shape (Action : Tool) return Guikit.Draw.Icon_Asset is
   begin
      if not Done (Action) then
         Parsed (Action) := Guikit.Draw.Parse_Icon_Asset (Definition (Action));
         Done (Action) := True;
      end if;
      return Parsed (Action);
   end Shape;

end Books.Rendering.Icons;
