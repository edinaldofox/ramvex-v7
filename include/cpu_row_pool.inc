%ifndef RAMVEX_CPU_ROW_POOL
%define RAMVEX_CPU_ROW_POOL

%include "structures.inc"

CPU_ROW_MAX_THREADS equ 64

struc CpuRowPool
 .storage: resb Arena_size
 .workers: resq 1
 .threads: resd 1
 .features: resd 1
 .epoch: resd 1
 .pending: resd 1
 .stopping: resd 1
 .pad: resd 1
 .kernel: resq 1
 .input: resq 1
 .output: resq 1
 .pair_stride: resq 1
endstruc

%endif
