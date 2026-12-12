; Constantes da ABI Linux x86-64.
SYS_write  equ 1
SYS_close  equ 3
SYS_fstat  equ 5
SYS_mmap   equ 9
SYS_mprotect equ 10
SYS_munmap equ 11
SYS_rt_sigprocmask equ 14
SYS_mincore equ 27
SYS_clone  equ 56
SYS_exit   equ 60
SYS_futex  equ 202
SYS_clock_gettime equ 228
SYS_exit_group equ 231
SYS_openat equ 257

PROT_READ     equ 0x1
PROT_WRITE    equ 0x2
PROT_NONE     equ 0
MAP_PRIVATE   equ 0x02
MAP_ANONYMOUS equ 0x20

CLONE_VM             equ 0x00000100
CLONE_FS             equ 0x00000200
CLONE_FILES          equ 0x00000400
CLONE_SIGHAND        equ 0x00000800
CLONE_THREAD         equ 0x00010000
CLONE_SYSVSEM        equ 0x00040000
CLONE_PARENT_SETTID  equ 0x00100000
CLONE_CHILD_CLEARTID equ 0x00200000
FUTEX_WAIT         equ 0
FUTEX_WAKE         equ 1
FUTEX_PRIVATE_FLAG equ 128
SIG_BLOCK   equ 0
SIG_SETMASK equ 2

AT_FDCWD   equ -100
O_CLOEXEC  equ 0o2000000
O_NONBLOCK equ 0o4000
CLOCK_MONOTONIC equ 1

STAT_SIZE equ 144
STAT_MODE equ 24
STAT_FILE_SIZE equ 48
S_IFMT equ 0o170000
S_IFREG equ 0o100000

ENOENT    equ 2
EINTR     equ 4
EIO       equ 5
ENOMEM    equ 12
EBUSY     equ 16
ENODEV    equ 19
EINVAL    equ 22
ENOSPC    equ 28
ERANGE    equ 34
EOVERFLOW equ 75
ENOTSUP   equ 95
