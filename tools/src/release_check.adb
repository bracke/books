with Ada.Command_Line;
with Project_Tools.Processes; use Project_Tools.Processes;

procedure Release_Check is
begin
   if Run_Status ("release evidence", ".", "./tools/bin/release_report",
                  Arguments ([Argument ("--validate"), Argument ("--check")])) /= 0
   then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Release_Check;
