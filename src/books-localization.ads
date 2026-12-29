package Books.Localization is
   type Language is (Automatic, English, German,
                     Danish, Swedish, Norwegian, Finnish, Dutch, French, Spanish, Italian, Portuguese,
                     Arabic, Persian, Hebrew, Urdu, Yiddish);
   --  The BCP 47 tag of each language but Automatic.
   function Tag (Value : Language) return String;
   --  Called by the UI thread only. Book content never enters the catalogue.
   procedure Select_Language (Value : Language);
   function Text (Key : String) return String;
   --  The message Key with {First} set to First_Value and {Second} to
   --  Second_Value (none where Second is "").
   function Text (Key, First, First_Value : String; Second, Second_Value : String := "") return String;
   function Complete return Boolean;
   --  The language the reader reads in, as a BCP 47 tag: the one chosen, or
   --  the host's. Called by the UI thread only.
   function Locale_Code return String;
   --  Whether that language is written right to left (Arabic, Persian,
   --  Hebrew, Urdu, Yiddish): the window is then drawn mirrored.
   function Right_To_Left return Boolean;
end Books.Localization;
