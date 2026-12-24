package Books.Localization is
   type Language is (Automatic, English, German);
   --  Called by the UI thread only. Book content never enters the catalogue.
   procedure Select_Language (Value : Language);
   function Text (Key : String) return String;
   function Complete return Boolean;
   --  The language the reader reads in, as a BCP 47 tag: the one chosen, or
   --  the host's. Called by the UI thread only.
   function Locale_Code return String;
end Books.Localization;
