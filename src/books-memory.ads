--  The process-wide memory limit (Limits.Max_Process).
package Books.Memory is
   --  Have the host refuse this process memory past Limits.Max_Process
   --  (Hostkit.Memory_Ceiling): the data-size limit on Linux, a job object on
   --  Windows. A lower ceiling, as a user or a shell set, stays. Whether the
   --  host now enforces one at most that high: False on macOS, which has no
   --  ceiling to set, or where the host refused. Books.Heap caps Ada's own
   --  allocations on every host either way; where this is False it counts
   --  the rest of the process's footprint against the same limit too.
   function Cap return Boolean;
end Books.Memory;
