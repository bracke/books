--  The process-wide memory limit (Limits.Max_Process).
package Books.Memory is
   --  Lower the host's data-size limit to Limits.Max_Process where it is
   --  higher; a lower one, as a user or a shell set, stays. Whether the
   --  process is now within one at most that high: False where the host has
   --  no such limit (Windows) or refused it.
   function Cap return Boolean;
end Books.Memory;
