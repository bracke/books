; Inno Setup script for Books' Windows installer.
;
;   iscc /DAppVersion=0.1.0 /DNumericVersion=0.1.0.0 /DSourceDir=STAGED
;        /DOutputDir=OUT /DOutputName=books-0.1.0-windows-x86_64-setup
;        packaging\windows\books.iss
;
; tools/bin/package_installers runs it so. STAGED holds bin\books.exe with
; its DLLs and share\ beside bin\, which the program finds there. It is
; installed as it is. A user without administrator rights can install for
; themselves alone; the setup asks. books.ico beside this script is drawn
; from share\icons\hicolor\scalable\apps\books.svg by package_installers.
;
; The setup offers Books for .epub, .cbz, .cbr, .cb7 and .cbt files: double-clicking one passes its
; path to books.exe, which opens it. Books is added to "Open with" and
; does not take the default from another reader already chosen.
;
; The installer is not signed: Windows SmartScreen warns about it until
; "More info" and "Run anyway" are chosen.

#ifndef AppVersion
  #error AppVersion must be defined
#endif
#ifndef NumericVersion
  #error NumericVersion must be defined
#endif
#ifndef SourceDir
  #error SourceDir must be defined
#endif
#ifndef OutputDir
  #error OutputDir must be defined
#endif
#ifndef OutputName
  #error OutputName must be defined
#endif

[Setup]
; Identifies the application to Windows across versions: never change it.
AppId={{E3302B8A-82D0-4873-BE70-496DB7FACBF8}
AppName=Books
AppVersion={#AppVersion}
AppVerName=Books {#AppVersion}
AppPublisherURL=https://github.com/bracke/books
AppSupportURL=https://github.com/bracke/books/issues
VersionInfoVersion={#NumericVersion}
DefaultDirName={autopf}\Books
DefaultGroupName=Books
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\share\icons\books.ico
SetupIconFile=books.ico
ChangesAssociations=yes
OutputDir={#OutputDir}
OutputBaseFilename={#OutputName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Registry]
Root: HKA; Subkey: "Software\Classes\.epub\OpenWithProgids"; ValueType: string; ValueName: "Books.epub"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Books.epub"; ValueType: string; ValueName: ""; ValueData: "EPUB book"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Books.epub\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\share\icons\books.ico"
Root: HKA; Subkey: "Software\Classes\Books.epub\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\bin\books.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\Applications\books.exe\SupportedTypes"; ValueType: string; ValueName: ".epub"; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\.cbz\OpenWithProgids"; ValueType: string; ValueName: "Books.cbz"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Books.cbz"; ValueType: string; ValueName: ""; ValueData: "Comic book"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Books.cbz\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\share\icons\books.ico"
Root: HKA; Subkey: "Software\Classes\Books.cbz\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\bin\books.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\Applications\books.exe\SupportedTypes"; ValueType: string; ValueName: ".cbz"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.cbr\OpenWithProgids"; ValueType: string; ValueName: "Books.cbr"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Books.cbr"; ValueType: string; ValueName: ""; ValueData: "Comic book"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Books.cbr\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\share\icons\books.ico"
Root: HKA; Subkey: "Software\Classes\Books.cbr\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\bin\books.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\Applications\books.exe\SupportedTypes"; ValueType: string; ValueName: ".cbr"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.cb7\OpenWithProgids"; ValueType: string; ValueName: "Books.cb7"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Books.cb7"; ValueType: string; ValueName: ""; ValueData: "Comic book"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Books.cb7\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\share\icons\books.ico"
Root: HKA; Subkey: "Software\Classes\Books.cb7\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\bin\books.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\Applications\books.exe\SupportedTypes"; ValueType: string; ValueName: ".cb7"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\.cbt\OpenWithProgids"; ValueType: string; ValueName: "Books.cbt"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Books.cbt"; ValueType: string; ValueName: ""; ValueData: "Comic book"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Books.cbt\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\share\icons\books.ico"
Root: HKA; Subkey: "Software\Classes\Books.cbt\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\bin\books.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\Applications\books.exe\SupportedTypes"; ValueType: string; ValueName: ".cbt"; ValueData: ""; Flags: uninsdeletevalue
; A catalogue's sign-in in the web browser answers with an opds: link.
Root: HKA; Subkey: "Software\Classes\opds"; ValueType: string; ValueName: ""; ValueData: "URL:OPDS catalogue sign-in"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\opds"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\opds\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\bin\books.exe"" ""%1"""

[Icons]
Name: "{autoprograms}\Books"; Filename: "{app}\bin\books.exe"; WorkingDir: "{userdocs}"; IconFilename: "{app}\share\icons\books.ico"
Name: "{autodesktop}\Books"; Filename: "{app}\bin\books.exe"; WorkingDir: "{userdocs}"; IconFilename: "{app}\share\icons\books.ico"; Tasks: desktopicon

[Run]
Filename: "{app}\bin\books.exe"; WorkingDir: "{userdocs}"; Description: "{cm:LaunchProgram,Books}"; Flags: nowait postinstall skipifsilent
