/*
 * Lets the engine start its own programs on Android 10 and later.
 *
 * Android doesn't let an app run a program file it unpacked itself: execve() on it is refused.
 * It does let an app run what came inside its APK, and map its own files as code. So the
 * engine's loader (glibc's ld.so) ships in the APK as libinkld.so, and every program is started
 * as "libinkld.so --preload libinkexec.so <program> <arguments>".
 *
 * This library is what keeps that going. It's loaded into each of the engine's programs, stands
 * in for the exec functions there, and starts whatever they start the same way.
 *
 * It also stands in for mprotect. Windows programs are mapped from their files, changed in memory
 * and then made executable. Android refuses that last step for apps built for Android 10 and
 * later, but allows it for memory that has no file behind it. So when it's refused, the changed
 * part moves to such memory, at the same address, and the step is taken again.
 *
 * It runs inside glibc programs but is built with the Android NDK, so it uses no C library:
 * only system calls, and the few glibc functions it declares weak below.
 */
#define EXPORT __attribute__((visibility("default")))
#define WEAK __attribute__((weak))
#define NULL ((void*)0)

typedef unsigned long size_t;
typedef long ssize_t;
typedef int pid_t;

#define AT_FDCWD (-100)
#define ENOENT 2
#define E2BIG 7
#define EACCES 13
#define ENOSYS 38
#define PATH_SIZE 512
#define MAX_ARGS 4096

#define SYS_openat 56
#define SYS_close 57
#define SYS_pread64 67
#define SYS_readlinkat 78
#define SYS_read 63
#define SYS_munmap 215
#define SYS_mremap 216
#define SYS_execve 221
#define SYS_mmap 222
#define SYS_mprotect 226

#define PROT_READ 1
#define PROT_WRITE 2
#define PROT_EXEC 4
#define MAP_PRIVATE 2
#define MAP_ANONYMOUS 0x20
#define MREMAP_MAYMOVE 1
#define MREMAP_FIXED 2

/* From glibc, found when the library is loaded. */
extern WEAK int* __errno_location(void);
extern WEAK void* dlsym(void* handle, const char* name);
extern WEAK char** environ;
#define RTLD_NEXT ((void*)-1L)

static long call6(long n, long a, long b, long c, long d, long e, long f) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    register long x3 __asm__("x3") = d;
    register long x4 __asm__("x4") = e;
    register long x5 __asm__("x5") = f;
    __asm__ volatile("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x5) : "memory", "cc");
    return x0;
}

static long call(long n, long a, long b, long c, long d) {
    return call6(n, a, b, c, d, 0, 0);
}

static int fail(long error) {
    if (__errno_location) *__errno_location() = (int)error;
    return -1;
}

static size_t length(const char* s) {
    size_t n = 0;
    while (s[n]) n++;
    return n;
}

static int has_slash(const char* s) {
    for (; *s; s++) if (*s == '/') return 1;
    return 0;
}

static int starts(const char* s, const char* with) {
    while (*with) if (*s++ != *with++) return 0;
    return 1;
}

static unsigned read_le(const unsigned char* p, int bytes) {
    unsigned v = 0;
    for (int i = bytes - 1; i >= 0; i--) v = v << 8 | p[i];
    return v;
}

/* 1 for an ARM64 program that asks for glibc's loader, 0 for anything else, -errno if unreadable. */
static int needs_loader(const char* path) {
    unsigned char head[64], entry[56];
    char interpreter[PATH_SIZE];
    int result = 0;
    long fd = call(SYS_openat, AT_FDCWD, (long)path, 02000000 /* O_CLOEXEC */, 0);
    if (fd < 0) return (int)fd;
    if (call(SYS_pread64, fd, (long)head, sizeof head, 0) != sizeof head) goto done;
    if (head[0] != 0x7f || head[1] != 'E' || head[2] != 'L' || head[3] != 'F' || head[4] != 2) goto done;
    if (read_le(head + 18, 2) != 183 /* AArch64 */) goto done;
    unsigned long table = read_le(head + 32, 4);
    unsigned count = read_le(head + 56, 2), size = read_le(head + 54, 2);
    if (size != sizeof entry) goto done;
    for (unsigned i = 0; i < count; i++) {
        if (call(SYS_pread64, fd, (long)entry, sizeof entry, (long)(table + i * size)) != sizeof entry) break;
        if (read_le(entry, 4) != 3 /* PT_INTERP */) continue;
        long n = call(SYS_pread64, fd, (long)interpreter, PATH_SIZE - 1, (long)read_le(entry + 8, 4));
        if (n <= 0) break;
        interpreter[n] = 0;
        for (const char* s = interpreter; *s; s++) {
            if (starts(s, "/ld-linux-aarch64")) {
                result = 1;
                break;
            }
        }
        break;
    }
done:
    call(SYS_close, fd, 0, 0, 0);
    return result;
}

/* Where libinkld.so is: it's the program this process was started as. Empty if it wasn't. */
static size_t loader_path(char* out) {
    static const char name[] = "/libinkld.so";
    long n = call(SYS_readlinkat, AT_FDCWD, (long)"/proc/self/exe", (long)out, PATH_SIZE - 32);
    long tail = sizeof name - 1;
    if (n <= tail) return 0;
    out[n] = 0;
    return starts(out + n - tail, name) ? (size_t)n : 0;
}

struct command {
    char loader[PATH_SIZE], hook[PATH_SIZE];
};

static int count_args(char* const argv[]) {
    int n = 0;
    while (argv && argv[n]) n++;
    return n;
}

/* Fills in the loader and its arguments. False when the program can be started as it is. */
static int through_loader(struct command* c, const char* path, char* const argv[], int argc, const char** out) {
    size_t n;
    if (needs_loader(path) != 1 || !(n = loader_path(c->loader))) return 0;
    static const char name[] = "libinkexec.so";
    size_t dir = n - (sizeof "libinkld.so" - 1);
    for (size_t i = 0; i < dir; i++) c->hook[i] = c->loader[i];
    for (size_t i = 0; i < sizeof name; i++) c->hook[dir + i] = name[i];
    int i = 0;
    out[i++] = c->loader;
    out[i++] = "--preload";
    out[i++] = c->hook;
    if (argc > 0) {
        out[i++] = "--argv0";
        out[i++] = argv[0];
    }
    out[i++] = path;
    for (int a = 1; a < argc; a++) out[i++] = argv[a];
    out[i] = NULL;
    return 1;
}

#define EXTRA_ARGS 8

EXPORT int execve(const char* path, char* const argv[], char* const envp[]) {
    int argc = count_args(argv);
    if (argc > MAX_ARGS) return fail(E2BIG);
    const char* args[argc + EXTRA_ARGS];
    struct command c;
    long r = through_loader(&c, path, argv, argc, args)
        ? call(SYS_execve, (long)c.loader, (long)args, (long)envp, 0)
        : call(SYS_execve, (long)path, (long)argv, (long)envp, 0);
    return fail(-r);
}

EXPORT int execv(const char* path, char* const argv[]) {
    return execve(path, argv, &environ ? environ : (char**)NULL);
}

/* Looks a bare program name up in PATH, like the C library does. */
static const char* resolve(const char* file, char* out) {
    if (!*file || has_slash(file)) return file;
    const char* path = NULL;
    if (&environ && environ) {
        for (char** e = environ; *e; e++) if (starts(*e, "PATH=")) path = *e + 5;
    }
    size_t len = length(file);
    while (path && *path) {
        size_t n = 0;
        while (path[n] && path[n] != ':') n++;
        if (n && n + len + 2 <= PATH_SIZE) {
            for (size_t i = 0; i < n; i++) out[i] = path[i];
            out[n] = '/';
            for (size_t i = 0; i <= len; i++) out[n + 1 + i] = file[i];
            long fd = call(SYS_openat, AT_FDCWD, (long)out, 02000000, 0);
            if (fd >= 0) {
                call(SYS_close, fd, 0, 0, 0);
                return out;
            }
        }
        path += n;
        if (*path == ':') path++;
    }
    return NULL;
}

EXPORT int execvpe(const char* file, char* const argv[], char* const envp[]) {
    char found[PATH_SIZE];
    const char* path = resolve(file, found);
    return path ? execve(path, argv, envp) : fail(ENOENT);
}

EXPORT int execvp(const char* file, char* const argv[]) {
    return execvpe(file, argv, &environ ? environ : (char**)NULL);
}

typedef int (*spawn_fn)(pid_t*, const char*, const void*, const void*, char* const[], char* const[]);

static int spawn(const char* real, pid_t* pid, const char* path, const void* actions, const void* attributes, char* const argv[], char* const envp[]) {
    spawn_fn next = dlsym ? (spawn_fn)dlsym(RTLD_NEXT, real) : NULL;
    if (!next) return ENOSYS;
    int argc = count_args(argv);
    if (argc > MAX_ARGS) return E2BIG;
    const char* args[argc + EXTRA_ARGS];
    struct command c;
    if (through_loader(&c, path, argv, argc, args)) return next(pid, c.loader, actions, attributes, (char* const*)args, envp);
    return next(pid, path, actions, attributes, argv, envp);
}

EXPORT int posix_spawn(pid_t* pid, const char* path, const void* actions, const void* attributes, char* const argv[], char* const envp[]) {
    return spawn("posix_spawn", pid, path, actions, attributes, argv, envp);
}

EXPORT int posix_spawnp(pid_t* pid, const char* file, const void* actions, const void* attributes, char* const argv[], char* const envp[]) {
    char found[PATH_SIZE];
    const char* path = resolve(file, found);
    return path ? spawn("posix_spawn", pid, path, actions, attributes, argv, envp) : ENOENT;
}

/* A stretch of memory, as /proc/self/maps lists it. */
struct area {
    unsigned long start, end, inode;
    char access[4];
};

/* The first private stretch with a file behind it that reaches into [from, to). */
static int find_mapped_file(unsigned long from, unsigned long to, struct area* a) {
    char buffer[1024];
    int field = 0, letter = 0, found = 0;
    long n, fd = call(SYS_openat, AT_FDCWD, (long)"/proc/self/maps", 02000000, 0);
    if (fd < 0) return 0;
    a->start = a->end = a->inode = 0;
    while (!found && (n = call(SYS_read, fd, (long)buffer, sizeof buffer, 0)) > 0) {
        for (long i = 0; i < n; i++) {
            char c = buffer[i];
            if (c == '\n') {
                if (a->start >= to) goto done;
                if (a->end > from && a->inode && a->access[3] == 'p') {
                    found = 1;
                    break;
                }
                a->start = a->end = a->inode = 0;
                field = letter = 0;
                continue;
            }
            /* start-end access offset device inode name */
            unsigned digit = c >= 'a' ? c - 'a' + 10u : c - '0' + 0u;
            if (field == 0) {
                if (c == '-') field = 1;
                else a->start = a->start << 4 | digit;
            }
            else if (field == 1) {
                if (c == ' ') field = 2;
                else a->end = a->end << 4 | digit;
            }
            else if (field < 6) {
                if (c == ' ') field++;
                else if (field == 2 && letter < 4) a->access[letter++] = c;
                else if (field == 5) a->inode = a->inode * 10 + digit;
            }
        }
    }
done:
    call(SYS_close, fd, 0, 0, 0);
    return found;
}

/* Puts a copy without a file behind it in place of the memory at start. The swap is one step, so
   other threads always find something there. */
static long leave_file(unsigned long start, unsigned long size, const char* access, int prot) {
    if (access[0] != 'r') {
        long r = call(SYS_mprotect, start, size, PROT_READ, 0);
        if (r < 0) return r;
    }
    long copy = call6(SYS_mmap, 0, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (copy < 0 && copy > -4096) return copy;
    /* Memory reads as zeros until written, so empty parts needn't take up any. */
    const unsigned long* from = (const unsigned long*)start;
    volatile unsigned long* to = (volatile unsigned long*)copy;
    for (size_t i = 0; i < size / sizeof *from; i++) if (from[i]) to[i] = from[i];
    long r = call(SYS_mprotect, copy, size, prot, 0);
    if (r >= 0) r = call6(SYS_mremap, copy, size, size, MREMAP_MAYMOVE | MREMAP_FIXED, start, 0);
    if (r < 0 && r > -4096) {
        call(SYS_munmap, copy, size, 0, 0);
        return r;
    }
    return 0;
}

EXPORT int mprotect(void* address, size_t size, int prot) {
    long r = call(SYS_mprotect, (long)address, size, prot, 0);
    if (r == -EACCES && (prot & PROT_EXEC)) {
        unsigned long at = (unsigned long)address, end = (at + size + 4095) & ~4095ul;
        struct area a;
        while (at < end && find_mapped_file(at, end, &a)) {
            unsigned long from = a.start > at ? a.start : at, to = a.end < end ? a.end : end;
            if (leave_file(from, to - from, a.access, prot) < 0) break;
            at = to;
        }
        r = call(SYS_mprotect, (long)address, size, prot, 0);
    }
    return r < 0 ? fail(-r) : 0;
}
