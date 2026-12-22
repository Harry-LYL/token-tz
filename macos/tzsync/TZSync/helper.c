#include <Security/Authorization.h>
#include <Security/AuthorizationTags.h>
#include <stdio.h>
#include <string.h>

// 以管理员身份执行 /bin/sh -c <script>，使用系统原生授权弹窗（归属于本 App）。
// 返回 0 成功；负数表示失败。stdout/stderr 合并写入 outbuf。
int run_privileged(const char *script, char *outbuf, unsigned long outlen) {
    AuthorizationRef auth = NULL;
    OSStatus st = AuthorizationCreate(NULL, kAuthorizationEmptyEnvironment,
        kAuthorizationFlagDefaults, &auth);
    if (st != errAuthorizationSuccess) {
        snprintf(outbuf, outlen, "authorization create failed (%d)", (int)st);
        return (int)st;
    }

    FILE *pipe = NULL;
    char *argv[] = { "-c", (char *)script, NULL };
    st = AuthorizationExecuteWithPrivileges(auth, "/bin/sh",
        kAuthorizationFlagDefaults, argv, &pipe);
    if (st != errAuthorizationSuccess) {
        snprintf(outbuf, outlen, "privileged execution failed (%d)", (int)st);
        AuthorizationFree(auth, kAuthorizationFlagDefaults);
        return (int)st;
    }

    size_t used = 0;
    if (pipe) {
        char buf[512];
        size_t n;
        while ((n = fread(buf, 1, sizeof(buf), pipe)) > 0) {
            size_t room = outlen - 1 - used;
            size_t take = n < room ? n : room;
            memcpy(outbuf + used, buf, take);
            used += take;
        }
        fclose(pipe);
    }
    outbuf[used] = '\0';
    AuthorizationFree(auth, kAuthorizationFlagDestroyRights);
    return 0;
}