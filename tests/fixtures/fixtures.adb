with Ada.Strings.Fixed;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with CryptoLib.Checksums;
with Zlib;

package body Fixtures is
   subtype Number is Long_Long_Integer;

   function LE (Value : Number; Width : Positive := 2) return String is
      V : Number := Value;
      Result : String (1 .. Width);
   begin
      for C of Result loop
         C := Character'Val (V mod 256);
         V := V / 256;
      end loop;
      pragma Assert (V = 0);
      return Result;
   end LE;

   function Compressed (Data : String) return String is
      use type Zlib.Status_Code;
      Status : Zlib.Status_Code;
      Raw : constant Zlib.Byte_Array := [for C of Data => Character'Pos (C)];
      Bytes : constant Zlib.Byte_Array := Zlib.Deflate_Raw (Raw, Zlib.Fixed, Status);
   begin
      if Status /= Zlib.Ok then
         raise Program_Error;
      end if;
      return [for B of Bytes => Character'Val (B)];
   end Compressed;

   function Build
     (Kind : Variant := Basic; Package_XML : String := OPF; Navigation_XML : String := Nav;
      Chapter_XML : String := Chapter; CSS : String := ""; Picture : String := "";
      Encryption : String := ""; Container_XML : String := ""; Second_Package : String := "";
      Extra : String := ""; Binary_Name : String := ""; Binary : String := "";
      Store_Binary : Boolean := False; Second_Binary_Name : String := ""; Second_Binary : String := "")
      return String is
      Content, Index : Unbounded_String;
      Count : Number := 0;
      procedure Add (Entry_Name, Text : String; Deflate : Boolean := False; Outside : Boolean := False) is
         Name : constant String :=
           (if Kind in Wrapped | Wrapped_Stray | Wrapped_Calibre and then not Outside
            then "A Book Title Longer Than Its Neighbours.epub/" & Entry_Name
            else Entry_Name);
         Payload : constant String := (if Deflate then Compressed (Text) else Text);
         Offset : constant Number := Number (Length (Content));
         Flag : constant Number :=
           (if not Deflate then 0 elsif Kind = Descriptor then 8 elsif Kind = Encrypted then 1 else 0);
         Common : constant String := LE (20) & LE (Flag)
           & LE (if Deflate and then Kind = Wrong_Method then 12 elsif Deflate then 8 else 0)
           & LE (0) & LE (33);
         Raw : constant CryptoLib.Checksums.Byte_Array := [for C of Text => Character'Pos (C)];
         Size : constant Number :=
           (if Deflate and then Kind = Oversized then 2 ** 27
            elsif Deflate and then Kind = Bad_Size then Text'Length + 1 else Text'Length);
         Sizes : constant String :=
           LE ((if Deflate and then Kind = Bad_CRC then 1 else Number (CryptoLib.Checksums.CRC32 (Raw))), 4)
           & LE (Payload'Length, 4) & LE (Size, 4);
         Lengths : constant String := LE (Name'Length) & LE (0);
      begin
         Append (Content, "PK" & LE (16#0403#) & Common & (if Flag = 8 then LE (0, 12) else Sizes)
                 & Lengths & Name & Payload);
         if Flag = 8 then
            Append (Content, "PK" & LE (16#0807#) & Sizes);
         end if;
         Append (Index, "PK" & LE (16#0201#) & LE (20) & Common & Sizes & Lengths & LE (0, 10)
                 & LE ((if Deflate and then Kind = Bad_Offset then 2 ** 30 else Offset), 4) & Name);
         Count := Count + 1;
      end Add;
   begin
      if Kind in Wrapped | Wrapped_Stray | Wrapped_Calibre then
         Add ("", "");
         Add ("META-INF/", "");
      end if;
      if Kind = Wrapped_Stray then
         Add ("stray.txt", "outside", Outside => True);
      end if;
      if Kind = Wrapped_Calibre then
         Add ("META-INF/calibre_bookmarks.txt", "bookmarks", Outside => True);
      end if;
      if Kind in Wrapped | Wrapped_Stray | Wrapped_Calibre then
         Add ("before.txt", "an entry before mimetype");
      end if;
      Add ("mimetype", (if Kind = Bad_Mime then "text/plain"
                        elsif Kind = Long_Mime then "application/epub+zip!" else "application/epub+zip"),
           Kind = Deflated_Mime);
      Add ((if Kind = No_Container then "other.xml" else "META-INF/container.xml"),
           (if Container_XML /= "" then Container_XML
            else "<container version=""1.0"" xmlns=""urn:oasis:names:tc:opendocument:xmlns:container"">"
                 & "<rootfiles><rootfile full-path=""book.opf"" media-type=""application/oebps-package+xml""/>"
                 & "</rootfiles></container>"));
      Add ("book.opf", Package_XML);
      if Second_Package /= "" then
         Add ("two.opf", Second_Package);
      end if;
      if Kind = DRM then
         Add ("META-INF/encryption.xml", Encryption_XML ("one.xhtml", "http://www.w3.org/2001/04/xmlenc#aes128-cbc"));
      elsif Encryption /= "" then
         Add ("META-INF/encryption.xml", Encryption);
      end if;
      Add ("nav.xhtml", Navigation_XML);
      if Picture /= "" then
         Add ("image", Picture);
      end if;
      if CSS /= "" then
         Add ("theme.css", CSS);
      end if;
      Add ((if Kind = Unsafe then "../one.xhtml" else "one.xhtml"), Chapter_XML, True);
      declare
         I : Natural := Extra'First;
      begin
         while I <= Extra'Last loop
            declare
               Name_End : constant Natural := Ada.Strings.Fixed.Index (Extra, [Separator], I + 1);
               Next : constant Natural := Ada.Strings.Fixed.Index (Extra, [Separator], Name_End + 1);
               Last : constant Natural := (if Next = 0 then Extra'Last else Next - 1);
            begin
               Add (Extra (I + 1 .. Name_End - 1), Extra (Name_End + 1 .. Last), True);
               I := Last + 1;
            end;
         end loop;
      end;
      if Second_Binary_Name /= "" then
         Add (Second_Binary_Name, Second_Binary);
      end if;
      if Binary_Name /= "" then
         Add (Binary_Name, Binary, not Store_Binary);
      end if;
      if Kind = Duplicate then
         Add ("one.xhtml", "duplicate");
      end if;
      --  Within the entry, directory and name limits, but past the decoded
      --  index budget: 3000 names of 4000 bytes.
      if Kind = Long_Names then
         for I in 1 .. 3_000 loop
            declare
               Image : constant String := Integer'Image (10_000 + I);
            begin
               Add ("pad/" & Image (Image'First + 1 .. Image'Last) & [1 .. 3_991 => 'a'], "");
            end;
         end loop;
      end if;
      declare
         Start : constant Number := Number (Length (Content));
         Bytes : constant Number := Number (Length (Index));
      begin
         Append (Content, Index);
         if Kind = Zip64 then
            Append (Content, "PK" & LE (16#0606#) & LE (44, 8) & LE (45) & LE (45) & LE (0, 8)
                    & LE (Count, 8) & LE (Count, 8) & LE (Bytes, 8) & LE (Start, 8)
                    & "PK" & LE (16#0706#) & LE (0, 4) & LE (Start + Bytes, 8) & LE (1, 4));
            Count := 65_535;
         end if;
         if Kind = Many then
            Count := 50_001;
         end if;
         Append (Content, "PK" & LE (16#0605#) & LE (0, 4) & LE (Count) & LE (Count)
                 & LE (Bytes, 4) & LE (Start, 4) & LE (0));
      end;
      return Slice (Content, 1, Length (Content) - Boolean'Pos (Kind = Truncated));
   end Build;

   function Outer (Inner : String; Name : String := "Book.EPUB"; Other_Name, Other : String := "")
     return String
   is
      Content, Index : Unbounded_String;
      Count : Number := 0;
      procedure Add (Entry_Name, Text : String) is
         Payload : constant String := Compressed (Text);
         Offset : constant Number := Number (Length (Content));
         Raw : constant CryptoLib.Checksums.Byte_Array := [for C of Text => Character'Pos (C)];
         Common : constant String := LE (20) & LE (0) & LE (8) & LE (0) & LE (33);
         Sizes : constant String :=
           LE (Number (CryptoLib.Checksums.CRC32 (Raw)), 4) & LE (Payload'Length, 4) & LE (Text'Length, 4);
         Lengths : constant String := LE (Entry_Name'Length) & LE (0);
      begin
         Append (Content, "PK" & LE (16#0403#) & Common & Sizes & Lengths & Entry_Name & Payload);
         Append (Index, "PK" & LE (16#0201#) & LE (20) & Common & Sizes & Lengths & LE (0, 10) & LE (Offset, 4)
                 & Entry_Name);
         Count := Count + 1;
      end Add;
   begin
      if Other_Name /= "" then
         Add (Other_Name, Other);
      end if;
      Add (Name, Inner);
      declare
         Start : constant Number := Number (Length (Content));
         Bytes : constant Number := Number (Length (Index));
      begin
         Append (Content, Index);
         Append (Content, "PK" & LE (16#0605#) & LE (0, 4) & LE (Count) & LE (Count) & LE (Bytes, 4) & LE (Start, 4)
                 & LE (0));
      end;
      return To_String (Content);
   end Outer;

   function Plain_Zip (Items : Members) return String is
      Content, Index : Unbounded_String;
      Count : Number := 0;
      procedure Add (Entry_Name, Text : String) is
         Payload : constant String := Compressed (Text);
         Offset : constant Number := Number (Length (Content));
         Raw : constant CryptoLib.Checksums.Byte_Array := [for C of Text => Character'Pos (C)];
         Common : constant String := LE (20) & LE (0) & LE (8) & LE (0) & LE (33);
         Sizes : constant String :=
           LE (Number (CryptoLib.Checksums.CRC32 (Raw)), 4) & LE (Payload'Length, 4) & LE (Text'Length, 4);
         Lengths : constant String := LE (Entry_Name'Length) & LE (0);
      begin
         Append (Content, "PK" & LE (16#0403#) & Common & Sizes & Lengths & Entry_Name & Payload);
         Append (Index, "PK" & LE (16#0201#) & LE (20) & Common & Sizes & Lengths & LE (0, 10) & LE (Offset, 4)
                 & Entry_Name);
         Count := Count + 1;
      end Add;
   begin
      for Item of Items loop
         Add (To_String (Item.Name), To_String (Item.Data));
      end loop;
      declare
         Start : constant Number := Number (Length (Content));
         Bytes : constant Number := Number (Length (Index));
      begin
         Append (Content, Index);
         Append (Content, "PK" & LE (16#0605#) & LE (0, 4) & LE (Count) & LE (Count) & LE (Bytes, 4) & LE (Start, 4)
                 & LE (0));
      end;
      return To_String (Content);
   end Plain_Zip;

   function Stored_Rar (Items : Members) return String is
      Result : Unbounded_String := To_Unbounded_String ("Rar!" & Character'Val (16#1A#) & Character'Val (7)
                                                        & Character'Val (0));
      --  A block: its header's CRC (the low half of the CRC-32 of the rest
      --  of the header), the header, then any data.
      procedure Block (Header : String; Data : String := "") is
         Raw : constant CryptoLib.Checksums.Byte_Array := [for C of Header => Character'Pos (C)];
      begin
         Append (Result, LE (Number (CryptoLib.Checksums.CRC32 (Raw)) mod 65_536) & Header & Data);
      end Block;
   begin
      Block (Character'Val (16#73#) & LE (0) & LE (13) & LE (0) & LE (0, 4));
      for Item of Items loop
         declare
            Name : constant String := To_String (Item.Name);
            Text : constant String := To_String (Item.Data);
            Raw : constant CryptoLib.Checksums.Byte_Array := [for C of Text => Character'Pos (C)];
         begin
            Block (Character'Val (16#74#) & LE (16#8000#) & LE (32 + Name'Length)
                   & LE (Text'Length, 4) & LE (Text'Length, 4) & Character'Val (0)
                   & LE (Number (CryptoLib.Checksums.CRC32 (Raw)), 4) & LE (16#21#, 4) & Character'Val (20)
                   & Character'Val (16#30#) & LE (Name'Length) & LE (16#20#, 4) & Name, Text);
         end;
      end loop;
      Block (Character'Val (16#7B#) & LE (16#4000#) & LE (7));
      return To_String (Result);
   end Stored_Rar;

   function Ustar (Items : Members) return String is
      Result : Unbounded_String;
      function Octal (Value : Natural; Width : Positive) return String is
         Digits_Of : String (1 .. Width - 1) := [others => '0'];
         V : Natural := Value;
      begin
         for I in reverse Digits_Of'Range loop
            Digits_Of (I) := Character'Val (48 + V mod 8);
            V := V / 8;
         end loop;
         return Digits_Of & Character'Val (0);
      end Octal;
      procedure Add (Name : String; Text : String; Kind : Character) is
         Header : String (1 .. 512) := [others => Character'Val (0)];
         Sum : Natural := 0;
      begin
         Header (1 .. Name'Length) := Name;
         Header (101 .. 108) := Octal (8#644#, 8);
         Header (109 .. 116) := Octal (0, 8);
         Header (117 .. 124) := Octal (0, 8);
         Header (125 .. 136) := Octal (Text'Length, 12);
         Header (137 .. 148) := Octal (0, 12);
         Header (149 .. 156) := [others => ' '];
         Header (157) := Kind;
         Header (258 .. 263) := "ustar" & Character'Val (0);
         Header (264 .. 265) := "00";
         for C of Header loop
            Sum := Sum + Character'Pos (C);
         end loop;
         Header (149 .. 155) := Octal (Sum, 7);
         Append (Result, Header & Text & [1 .. (512 - Text'Length mod 512) mod 512 => Character'Val (0)]);
      end Add;
   begin
      Add ("pages/", "", '5');
      for Item of Items loop
         Add (To_String (Item.Name), To_String (Item.Data), '0');
      end loop;
      return To_String (Result) & [1 .. 1024 => Character'Val (0)];
   end Ustar;

   function Renditions (Selection : String := "rendition:media=""(min-width: 1000px)""";
                        Mapping : Boolean := True) return String is
      function Word (I : Positive; German : Boolean) return String is
        (if German then (case I is when 1 => "Erste", when 2 => "Zweite", when 3 => "Dritte", when 4 => "Vierte",
                                    when 5 => "Fuenfte", when others => "Sechste")
         else (case I is when 1 => "First", when 2 => "Second", when 3 => "Third", when 4 => "Fourth",
                          when 5 => "Fifth", when others => "Sixth"));
      Filler : constant String := " words to fill the page, and more words, so that every paragraph takes"
        & " several lines of the narrow page and the chapter runs over several pages.";
      function Body_Of (Prefix : String; Names : String) return String is
         Result : Unbounded_String;
      begin
         for I in 1 .. 6 loop
            Append (Result, "<p id=""" & Prefix & Character'Val (48 + I) & """>"
                    & Word (I, Names = "de") & Filler & "</p>");
         end loop;
         return "<html xmlns=""http://www.w3.org/1999/xhtml""><head><title>t</title></head><body>"
           & To_String (Result) & "</body></html>";
      end Body_Of;
      function Replaced (S, From, Into : String) return String is
         At_From : constant Positive := Ada.Strings.Fixed.Index (S, From);
      begin
         return Ada.Strings.Fixed.Replace_Slice (S, At_From, At_From + From'Length - 1, Into);
      end Replaced;
      --  Each with a second chapter, "End" and "Ende".
      function Two_Chapters (Package_XML, Second_Chapter : String) return String is
        (Replaced (Replaced (Package_XML, "</manifest>", "<item id=""c2"" href=""" & Second_Chapter
                             & """ media-type=""application/xhtml+xml""/></manifest>"),
                   "</spine>", "<itemref idref=""c2""/></spine>"));
      function Short (Word : String) return String is
        ("<html xmlns=""http://www.w3.org/1999/xhtml""><head><title>t</title></head><body><p>" & Word
         & "</p></body></html>");
      First : constant String := Two_Chapters (OPF, "end.xhtml");
      Second : constant String :=
        Two_Chapters (Replaced (Replaced (OPF, ">Fixture<", ">Zweite<"), "href=""one.xhtml""", "href=""de.xhtml"""),
                      "ende.xhtml");
      Map : constant String :=
        "<html xmlns=""http://www.w3.org/1999/xhtml"" xmlns:epub=""http://www.idpf.org/2007/ops""><head>"
        & "<meta name=""epub.multiple.renditions.version"" content=""1.0""/></head><body>"
        & "<nav epub:type=""resource-map"">"
        & "<ul><li><a href=""one.xhtml#p3"" epub:rendition=""book.opf""/></li>"
        & "<li><a href=""de.xhtml#q3"" epub:rendition=""two.opf""/></li></ul>"
        & "<ul><li><a href=""book.opf#epubcfi(/6/2!/4/10)""/></li>"
        & "<li><a href=""two.opf#epubcfi(/6/2!/4/12)""/></li></ul></nav></body></html>";
   begin
      return Build
        (Package_XML => First, Chapter_XML => Body_Of ("p", "en"), Second_Package => Second,
         Container_XML => "<container version=""1.0"" xmlns=""urn:oasis:names:tc:opendocument:xmlns:container"" "
           & "xmlns:rendition=""http://www.idpf.org/2013/rendition""><rootfiles>"
           & "<rootfile full-path=""book.opf"" media-type=""application/oebps-package+xml""/>"
           & "<rootfile full-path=""two.opf"" media-type=""application/oebps-package+xml"" " & Selection & "/>"
           & "</rootfiles>"
           & (if Mapping then "<links><link href=""map.xhtml"" rel=""mapping"" media-type=""application/xhtml+xml""/>"
              & "</links>" else "")
           & "</container>",
         Extra => File ("de.xhtml", Body_Of ("q", "de")) & File ("end.xhtml", Short ("End"))
           & File ("ende.xhtml", Short ("Ende")) & (if Mapping then File ("map.xhtml", Map) else ""));
   end Renditions;

   procedure Write (Path : String; Data : String) is
      package IO renames Ada.Streams.Stream_IO;
      File : IO.File_Type;
   begin
      IO.Create (File, IO.Out_File, Path);
      String'Write (IO.Stream (File), Data);
      IO.Close (File);
   end Write;
end Fixtures;
