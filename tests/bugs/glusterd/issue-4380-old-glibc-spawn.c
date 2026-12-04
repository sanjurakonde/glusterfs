/*
 * Issue #4380 test helper (LD_PRELOAD shim).
 *
 * Emulates the posix_spawnp() behaviour of older glibc (e.g. 2.28 on EL8,
 * where the issue was reported): when the program to spawn does not exist,
 * posix_spawnp() still returns success and the child exits with 127 (see
 * the strace in the issue), instead of returning ENOENT like newer glibc.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <spawn.h>
#include <unistd.h>

typedef int (*spawnp_fn_t)(pid_t *, const char *,
                           const posix_spawn_file_actions_t *,
                           const posix_spawnattr_t *, char *const[],
                           char *const[]);

int
posix_spawnp(pid_t *pid, const char *file,
             const posix_spawn_file_actions_t *file_actions,
             const posix_spawnattr_t *attrp, char *const argv[],
             char *const envp[])
{
    static spawnp_fn_t real = NULL;
    char *const fail_argv[] = {"/bin/sh", "-c", "exit 127", NULL};
    int ret;

    if (!real)
        real = (spawnp_fn_t)dlsym(RTLD_NEXT, "posix_spawnp");

    ret = real(pid, file, file_actions, attrp, argv, envp);
    if (ret != ENOENT)
        return ret;

    /* Old glibc: report success, the child fails to exec and exits 127. */
    return real(pid, "/bin/sh", file_actions, attrp, fail_argv, envp);
}
