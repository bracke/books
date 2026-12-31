package Books.Errors with Pure is
   type Category is (Success, IO, Malformed, Unsupported, Limit, Cancelled, Stale, Persistence, Renderer);
   type Code is (OK, Read_Error, Invalid_Zip, Invalid_Path, Duplicate_Name, Integrity_Error,
                 Encrypted, DRM_Protected, DRM_Adobe, DRM_LCP, DRM_Apple,
                 Unsupported_Method, Too_Large, Stopped, Source_Changed, Missing,
                 Invalid_Mimetype, Invalid_URI, Invalid_XML, Invalid_Package, Unsupported_Content,
                 Save_Error, Layout_Error, Window_Error, No_Selection, No_Match, No_Speech,
                 No_Sound, No_Video, Invalid_Pattern, Plain_Copy, Print_Error,
                 Marks_Imported, Nothing_Imported, Unreadable_Marks);

   --  Stable catalogue keys are independent of ordinal positions.
   function Key (Value : Code) return String is
     (case Value is
         when OK => "status.ok",
         when Read_Error => "error.read",
         when Invalid_Zip => "error.zip",
         when Invalid_Path => "error.path",
         when Duplicate_Name => "error.duplicate",
         when Integrity_Error => "error.integrity",
         when Encrypted => "error.encrypted",
         when DRM_Protected => "error.drm",
         when DRM_Adobe => "error.drm.adobe",
         when DRM_LCP => "error.drm.lcp",
         when DRM_Apple => "error.drm.apple",
         when Unsupported_Method => "error.method",
         when Too_Large => "error.limit",
         when Stopped => "error.cancelled",
         when Source_Changed => "error.stale",
         when Missing => "error.missing",
         when Invalid_Mimetype => "error.mimetype",
         when Invalid_URI => "error.uri",
         when Invalid_XML => "error.xml",
         when Invalid_Package => "error.package",
         when Unsupported_Content => "error.content",
         when Save_Error => "error.save",
         when Layout_Error => "error.layout",
         when Window_Error => "error.window",
         when No_Selection => "error.selection",
         when No_Match => "error.no_match",
         when No_Speech => "error.speech",
         when No_Sound => "error.sound",
         when No_Video => "error.video",
         when Invalid_Pattern => "error.pattern",
         when Plain_Copy => "error.plain_copy",
         when Print_Error => "error.print",
         when Marks_Imported => "status.imported",
         when Nothing_Imported => "status.nothing_imported",
         when Unreadable_Marks => "error.import");

   function Kind (Value : Code) return Category is
     (case Value is
         when OK | Marks_Imported | Nothing_Imported => Success,
         when Read_Error | Print_Error => IO,
         when Encrypted | DRM_Protected | DRM_Adobe | DRM_LCP | DRM_Apple | Unsupported_Method | Unsupported_Content
           => Unsupported,
         when Too_Large => Limit,
         when Stopped => Cancelled,
         when Source_Changed => Stale,
         when Save_Error => Persistence,
         when Layout_Error | Window_Error => Renderer,
         when No_Speech | No_Sound | No_Video | Plain_Copy => Unsupported,
         when others => Malformed);
end Books.Errors;
