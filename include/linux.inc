; Constantes da ABI Linux x86-64.
SYS_write  equ 1
SYS_close  equ 3
SYS_fstat  equ 5
SYS_mmap   equ 9
SYS_munmap equ 11
SYS_mincore equ 27
SYS_exit   equ 60
SYS_openat equ 257

PROT_READ     equ 0x1
PROT_WRITE    equ 0x2
MAP_PRIVATE   equ 0x02
MAP_ANONYMOUS equ 0x20

AT_FDCWD   equ -100
O_CLOEXEC  equ 0o2000000
O_NONBLOCK equ 0o4000

STAT_SIZE equ 144
STAT_MODE equ 24
STAT_FILE_SIZE equ 48
S_IFMT equ 0o170000
S_IFREG equ 0o100000

ENOENT    equ 2
ENOMEM    equ 12
EBUSY     equ 16
ENODEV    equ 19
EINVAL    equ 22
ENOSPC    equ 28
ERANGE    equ 34
EOVERFLOW equ 75
ENOTSUP   equ 95
