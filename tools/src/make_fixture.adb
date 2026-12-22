with Ada.Command_Line;
with Fixtures;
procedure Make_Fixture is
begin
   Fixtures.Write (Ada.Command_Line.Argument (1), Fixtures.Build);
end Make_Fixture;
