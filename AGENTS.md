# Books development

Follow books_implementation_plan.md and record evidence in docs/TASK_STATUS.md.
Use Ada 2022 and the pinned compiler through Alire. Use Ada for project tools and fixtures.
Keep source lines within 120 characters. Run the tests from tests/ or use alr test at the root.

Books opens local publications in place. Preserve source files, keep resource lookup inside
the publication and omit library management. Keep shared ZIP and typography work in its
owning repository. Keep the document core testable without a window or GPU.

## Ada automation

Use Ada 2022 for automation, including builds, tests, fixture generators,
benchmarks, release checks and CI helpers. Do not create, generate, restore
or run scripts. This includes temporary wrappers and inline interpreter
commands. Use the existing compiled tools and pass arguments directly.
If a tool is missing, implement it in Ada and document how to build and
test it. Keep test inputs as data and use compiled helpers for executable
fixtures.
