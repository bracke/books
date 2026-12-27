with Ada.Directories;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Containers;
with Books.Errors; use Books.Errors;
with Books.Jobs;
with Books.Navigation; use Books.Navigation;
with Books.Publications;
with Books.Types;
with Fixtures;

procedure Test_Navigation is
   use type Books.Types.Occurrence_ID;
   Name : constant String := "obj/nav.epub";
   Book : Books.Containers.Source;
   Stop : Books.Jobs.Cancellation;
   P : Books.Publications.Publication;
   G : Guide;
   Status : Code;
   Legacy : constant String :=
     "<ncx xmlns='http://www.daisy.org/z3986/2005/ncx/'><navMap>"
     & "<navPoint><navLabel><text>Top</text></navLabel><content src='one.xhtml'/>"
     & "<navPoint><navLabel><text>Sub</text></navLabel><content src='one.xhtml#sub'/></navPoint>"
     & "</navPoint></navMap><pageList><pageTarget><navLabel><text>i</text></navLabel>"
     & "<content src='one.xhtml#p'/></pageTarget></pageList></ncx>";
   Modern : constant String :=
     "<!DOCTYPE html><html xmlns='http://www.w3.org/1999/xhtml' xmlns:e='http://www.idpf.org/2007/ops'>"
     & "<body><nav e:type='toc'><ol><li><a href='one.xhtml'>Part <i>I</i> start</a>"
     & "<ol><li><a href='one.xhtml#%6Fne'>One</a></li></ol></li><li><a href='../x'>X</a></li></ol></nav>"
     & "<nav e:type='page-list'><ol><li><a href='one.xhtml#p'>1</a></li></ol></nav>"
     & "<nav e:type='landmarks'><ol><li><a href='one.xhtml'>Start</a></li></ol></nav></body></html>";

   procedure Read (Data : String; Old : Boolean := False; Also_NCX : String := "") is
   begin
      Fixtures.Write (Name, Fixtures.Build
                        (Navigation_XML => Data,
                         Extra => (if Also_NCX = "" then "" else Fixtures.File ("toc.ncx", Also_NCX))));
      Books.Containers.Open (Book, Name, Stop, Status);
      Assert (Status = OK, "open");
      Books.Publications.Load (Book, Stop, P, Status);
      Assert (Status = OK, "package");
      if Old then
         P.NCX := P.Navigation;
         P.Navigation := Null_Unbounded_String;
      elsif Also_NCX /= "" then
         P.NCX := To_Unbounded_String ("toc.ncx");
      end if;
      P.Spine.Append (Books.Publications.Chapter'(2, To_Unbounded_String ("c"), False, False, others => <>));
      Load (Book, P, Stop, G, Status);
      Assert (Status = OK, "navigation");
   end Read;
begin
   Read (Modern);
   Assert (G.Lists (Contents).Last_Index = 3 and then G.Lists (Contents) (1).Label = "Part I start"
           and then G.Lists (Contents) (2).Parent = 1 and then G.Lists (Contents) (2).Fragment = "one"
           and then G.Lists (Contents) (2).Occurrence = 1, "nested links");
   Assert (G.Broken = 1 and then not G.Lists (Contents) (3).Accessible, "broken");
   Assert (G.Lists (Landmarks) (1).Label = "Start" and then G.Lists (Pages) (1).Label = "1", "nav roles");
   Read (Legacy, True);
   Assert (G.Lists (Contents) (1).Label = "Top" and then G.Lists (Contents) (2).Parent = 1
           and then G.Lists (Contents) (2).Label = "Sub" and then G.Lists (Pages) (1).Fragment = "p", "NCX");
   --  A navigation document whose contents lead nowhere, with a page list
   --  and landmarks, and an NCX: the NCX's contents and page list, the
   --  navigation document's landmarks, each entry once.
   Read ("<!DOCTYPE html><html xmlns='http://www.w3.org/1999/xhtml' xmlns:e='http://www.idpf.org/2007/ops'>"
         & "<body><nav e:type='toc'><ol><li><a href='../x'>X</a></li></ol></nav>"
         & "<nav e:type='page-list'><ol><li><a href='one.xhtml#q'>7</a></li></ol></nav>"
         & "<nav e:type='landmarks'><ol><li><a href='one.xhtml'>Start</a></li></ol></nav></body></html>",
         Also_NCX => Legacy);
   Assert (G.Lists (Contents) (1).Label = "Top" and then G.Lists (Pages).Last_Index = 1
           and then G.Lists (Pages) (1).Label = "i" and then G.Lists (Landmarks).Last_Index = 1
           and then G.Lists (Landmarks) (1).Label = "Start" and then G.Broken = 0,
           "the NCX in place of the navigation document, nothing twice:" & G.Lists (Pages).Last_Index'Image
           & G.Lists (Landmarks).Last_Index'Image & G.Broken'Image);
   Read ("<bad>");
   Assert (G.Used_Spine and then G.Warning = Invalid_XML and then G.Lists (Contents) (2).Occurrence = 2,
           "spine fallback");
   Read ("<html xmlns='http://www.w3.org/1999/xhtml'/>");
   Assert (G.Used_Spine and then G.Warning = Missing, "empty navigation");
   Stop.Cancel;
   Load (Book, P, Stop, G, Status);
   Assert (Status = Stopped and then G.Lists (Contents).Is_Empty, "cancel");
   Ada.Directories.Delete_File (Name);
end Test_Navigation;
