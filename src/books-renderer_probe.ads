--  Whether a renderer without a window can be made here without ending the
--  process. On some Macs, such as virtual ones whose Metal lacks argument
--  buffers, MoltenVK aborts the process while it creates its Vulkan
--  instance, which no status code reports. So Books asks a child process,
--  itself started with Probe_Argument, to make one first: the child's end
--  answers for this process.
package Books.Renderer_Probe is

   --  The argument a child is started with to make a renderer and say how
   --  that went in its exit status.
   Probe_Argument : constant String := "--probe-renderer";

   --  What a child started with Probe_Argument does: make a renderer without
   --  a window, and set the exit status to success when that worked.
   procedure Run_Probe;

   --  Whether making a renderer without a window is safe in this process:
   --  asked of a child once, the answer kept for the rest of the process.
   --  A child that cannot be started at all says nothing of the renderer,
   --  so it counts as safe, as before the probe.
   function Safe return Boolean;

   --  Whether opening the reading window is safe: Safe on macOS, where
   --  MoltenVK ends the process if Metal lacks what it needs (as on virtual
   --  Macs, whose window would need the same renderer); True elsewhere,
   --  with no child started.
   function Window_Safe return Boolean;

   --  Whether Program, started with Argument, ends with success: True also
   --  where it cannot be started; False where it fails, is ended by a
   --  signal or is still running after Most_Seconds, when it is stopped.
   --  Safe asks Books itself; tests ask helpers that fail or abort.
   function Answers (Program, Argument : String; Most_Seconds : Positive := 30) return Boolean;

end Books.Renderer_Probe;
