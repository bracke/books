package Payload is
   type Member is access constant String;
   Files : constant array (Positive range <>) of Member :=
     [new String'("bin/books"), new String'("LICENSE"), new String'("README.md"),
      new String'("share/applications/books.desktop"), new String'("share/icons/hicolor/scalable/apps/books.svg"),
      new String'("share/catalogs/books.catalog"), new String'("share/fonts/DejaVuSans.ttf"),
      new String'("share/fonts/DejaVu-NOTICE"), new String'("share/i18n/segmentation.i18ndata"),
      new String'("share/i18n/normalization.i18ndata"), new String'("share/i18n/uprops.i18ndata"),
      new String'("share/i18n/UNICODE-LICENSE"), new String'("share/i18n/I18N-LICENSE"),
      new String'("share/licenses/COMPONENTS"), new String'("share/licenses/df_vulkan"),
      new String'("share/licenses/hostkit"), new String'("share/licenses/humanize"),
      new String'("share/licenses/imagelib"), new String'("share/licenses/imagelib-NOTICE"),
      new String'("share/licenses/jpeglib"), new String'("share/licenses/giflib"),
      new String'("share/licenses/tomllib"), new String'("share/licenses/jsonlib"),
      new String'("share/licenses/cryptolib"), new String'("share/licenses/zlib"),
      new String'("share/licenses/messages"), new String'("share/licenses/shaping"),
      new String'("share/licenses/project_tools"),
      new String'("share/icons/hicolor/256x256/apps/books.png")];
   function Same (Left, Right : String) return Boolean;
end Payload;
