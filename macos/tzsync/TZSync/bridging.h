#ifndef TZSYNC_BRIDGING_H
#define TZSYNC_BRIDGING_H

/// 以管理员身份执行 shell 脚本，授权弹窗归属本 App。
/// @return 0 成功；-1 授权创建失败；-2 用户取消；-3 执行失败。
int run_privileged(const char *script, char *outbuf, unsigned long outlen);

#endif