package Books.Localization is
   type Language is (Automatic, English, German);
   --  Called by the UI thread only. Book content never enters the catalogue.
   procedure Select_Language (Value : Language);
   function Text (Key : String) return String;
   function Complete return Boolean;
end Books.Localization;
