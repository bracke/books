with Ada.Calendar;
with Books_Config;
with Ada.Command_Line;
with Ada.Strings.Unbounded;
with Guikit.Vulkan;
with Hostkit.Host;
with Hostkit.Spawn;
with Hostkit.Spawn.Supervision;

package body Books.Renderer_Probe is
   use type Guikit.Vulkan.Vulkan_Status;
   use type Hostkit.Spawn.Spawn_Outcome;
   use type Hostkit.Spawn.Wait_State;
   use type Ada.Calendar.Time;

   procedure Run_Probe is
      Device : Guikit.Vulkan.Vulkan_Renderer;
      Made : constant Boolean :=
        Guikit.Vulkan.Initialize_Headless (Device, 16, 16) = Guikit.Vulkan.Vulkan_Swapchain_Ready;
   begin
      Guikit.Vulkan.Shutdown (Device);
      Ada.Command_Line.Set_Exit_Status (if Made then Ada.Command_Line.Success else Ada.Command_Line.Failure);
   end Run_Probe;

   function Answers (Program, Argument : String; Most_Seconds : Positive := 30) return Boolean is
      Arguments : Hostkit.String_Vectors.Vector;
      With_Options : Hostkit.Spawn.Options;
      Child : Hostkit.Spawn.Process_Handle;
      Status : Hostkit.Spawn.Status;
      Deadline : constant Ada.Calendar.Time := Ada.Calendar.Clock + Duration (Most_Seconds);
      Ended : Boolean := False;
   begin
      Arguments.Append (Ada.Strings.Unbounded.To_Unbounded_String (Argument));
      if Hostkit.Spawn.Start (Program, Arguments, With_Options, Child) /= Hostkit.Spawn.Spawn_Ok then
         return True;
      end if;
      loop
         Ended := Hostkit.Spawn.Wait (Child, Hostkit.Spawn.Wait_Poll, Status);
         exit when not Ended or else Status.State not in Hostkit.Spawn.Wait_Running | Hostkit.Spawn.Wait_Stopped
           | Hostkit.Spawn.Wait_Continued;
         if Ada.Calendar.Clock > Deadline then
            --  A driver that hangs while it starts is as unsafe as one that
            --  aborts.
            Ended := Hostkit.Spawn.Supervision.Stop_Now (Child);
            Ended := Hostkit.Spawn.Wait (Child, Hostkit.Spawn.Wait_Block, Status);
            Hostkit.Spawn.Release (Child);
            return False;
         end if;
         delay 0.02;
      end loop;
      Hostkit.Spawn.Release (Child);
      return Ended and then Status.State = Hostkit.Spawn.Wait_Exited and then Status.Exit_Code = 0;
   end Answers;

   protected Kept is
      procedure Get (Known : out Boolean; Value : out Boolean);
      procedure Set (Value : Boolean);
   private
      Asked : Boolean := False;
      Answer : Boolean := False;
   end Kept;

   protected body Kept is
      procedure Get (Known : out Boolean; Value : out Boolean) is
      begin
         Known := Asked;
         Value := Answer;
      end Get;
      procedure Set (Value : Boolean) is
      begin
         Asked := True;
         Answer := Value;
      end Set;
   end Kept;

   function Window_Safe return Boolean is
      pragma Warnings (Off, "condition is always*");
      On_Mac : constant Boolean := Books_Config.Alire_Host_OS = "macos";
      pragma Warnings (On, "condition is always*");
   begin
      return not On_Mac or else Safe;
   end Window_Safe;

   function Safe return Boolean is
      Known, Value : Boolean;
   begin
      Kept.Get (Known, Value);
      if not Known then
         declare
            Own : constant String := Hostkit.Host.Executable_Path;
         begin
            Value := Answers ((if Own = "" then Ada.Command_Line.Command_Name else Own), Probe_Argument);
            Kept.Set (Value);
         end;
      end if;
      return Value;
   end Safe;

end Books.Renderer_Probe;
