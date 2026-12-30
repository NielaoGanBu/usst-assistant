# 手动签名与 GitHub 发布

适用于 **v2.0.2 / 202 之后** 的版本。推送、打标签和 PR 都不会触发正式签名。普通 Android verification 不接触签名环境。

发布前设置 GitHub Actions 仓库变量 `USST_RELAY_DIGEST`。只填写管理员配置文件的 SHA-256 校验值（64 位小写十六进制），不上传配置文件本身。签名和发布阶段都会检查 APK 中的校验值，缺失时停止发布。

## 只签名，供指定人员覆盖测试

**默认勾选 `sign_only=true`**。只运行校验和受保护的签名任务，跳过有写权限的发布任务。不创建标签、草稿或 Release，不上传更新清单，不改变 Latest。测试人员需要手动安装。部署后请确认运行页面显示这个开关，旧版工作流会直接发布。

1. 以下以历史版本 `3.2.3 / 330` 为例。在评审后的 `main` 核对 `app/build.gradle.kts` 的版本与 `scripts/github_release.py` 中的预留值，如 `SIGN_ONLY_PREVIEW = "3.2.3-preview.330"`。保留原有 `android-release` 环境、审批、主分支限制、正式签名和仓库变量。每轮只签名分发新内容前，在代码评审中同时提高版本码并更新预留值。只签名没有公开标签，后续公开版必须严格超过此预留码，不能删除或回调预留值。
2. [仓库公开](https://github.com/NielaoGanBu/usst-assistant)，[登录并能读取仓库的用户可以下载 Actions artifact](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts)。环境审批和保留期限均无法限制下载者。因此在 `android-release` 环境另设 `SIGN_ONLY_PASSPHRASE`，使用密码管理器独立生成的 32 随机字节，编码为 64 位小写十六进制。每轮更换并仅通过安全渠道交给指定接收人。禁止复用签名凭证、在运行输入或日志里填写口令。缺失或格式不符时会在签名前停止。
3. Actions → **Publish signed Lite APK** → **Run workflow**，选择 `main`，填写 `version=3.2.3-preview.330` 和可公开的简短说明，保持 `sign_only` 勾选。审批前核对提交 SHA。脚本会核对原始证书、签名、ABI、版本、包名和配置摘要，使用 GnuPG 对称加密后解密复核 SHA-256，只上传 `app-release.apk.gpg`，保留 1 天。运行记录、版本、文件名和密文可以被仓库读者看到。过期不会撤销已下载的副本。
4. 从成功运行的 `encrypted-lite-版本号-运行号-尝试号` 下载并解压，在受信设备执行以下命令。通过 GnuPG 的交互提示输入口令。核对明文 SHA-256 与工作流 Verify 步骤输出一致，v2、v3 均通过，唯一签名证书的 SHA-256 与 `scripts/verify_release.py` 中的 `CERT` 一致。确认 `top.nyqking.tronclasslite`、`3.2.3-preview.330`、`330`、`arm64-v8a`，再在同签名正式版 3.2.2 / 329 上覆盖安装。不要卸载原应用或强制降级。

```bash
gpg --output app-release.apk --decrypt app-release.apk.gpg
sha256sum app-release.apk
apksigner verify --verbose --print-certs app-release.apk
aapt2 dump badging app-release.apk
```

## 公开发布正式版与同包名测试版

工作流的 `version` 输入决定发布通道。两条路径都用 `:app:assembleRelease`、包名 `top.nyqking.tronclasslite` 和同一个受保护的正式签名。独立的 `:app:assembleBeta` 仍使用 `.beta` 包名，不能拿它代替同包名测试版。源码中的 `versionName` 始终写成三段数字。表中 333 和 334 仅为后续流程示例。

|顺序|源码 versionName|源码 versionCode|工作流 version|发布结果|
|---|---|---|---|---|
|仅签名测试|3.2.3|330|3.2.3-preview.330|加密构件，跳过发布|
|上次正式版|3.2.3|331|3.2.3|Latest，含 latest.json|
|本次正式版|3.3.0|332|3.3.0|Latest，含 latest.json|
|后续公开测试示例|3.3.1|333|3.3.1-preview.333|Prerelease，含 preview.json|
|转正式版示例|3.3.1|334|3.3.1|Latest，含 latest.json|

每次都要先把更高的版本码评审合入主分支。测试版的后缀等于该次源码的版本码，签名时通过 `-PliteReleaseName` 仅为 release 变体加后缀。脚本检查所有分页标签、草稿和已发布版本。每个 `vX.Y.Z-preview.CODE` 保留的版本码也必须被下一版严格超过，失败留下的标签同样占号。目标版本必须高于上次正式版，且不得低于任一同包名测试系列的目标版本。测试版不得耗尽 Android 版本码上限。独立包早期的 `-beta.N` 标签不参与这个序列。

测试版建草稿及转公开时均指定 `prerelease=true` 和 `make_latest=false`，公开后重新确认 Latest 仍是原来的正式标签。正式版才以 `prerelease=false` 和 `make_latest=true` 公开。参见 [GitHub Releases API](https://docs.github.com/en/rest/releases/releases)。转正式版须重新构建更高版本码的正式 APK，不能直接编辑预发布状态或改附件名。

## 手动发布

1. 用 PR 按上表调整 `app/build.gradle.kts` 中的版本字段，等评审、测试及合并完成。不要把密钥、快照或签名信息放进仓库。
2. 仅在已获公开发布授权时，在 Actions → **Publish signed Lite APK** → **Run workflow** 选 `main`，按上表填入 **不含 v** 的完整版本号和公开说明，明确取消勾选 `sign_only`。不要输入密码。确认选择的提交可信且是预期发布版本。
3. 工作流使用触发时的固定 SHA。先无密钥跑单元测试、lint 和 debug 构建，再由独立的 `android-release` 环境签名。该环境只能允许 main，持有 `TRONCLASS_KEYSTORE_BASE64`（单行无换行）、`TRONCLASS_STORE_PASSWORD`、`TRONCLASS_KEY_ALIAS`、`TRONCLASS_KEY_PASSWORD`，不得把它们改成 PR 可见的仓库级变量或 Secrets。务必审阅合入 main 的工作流、构建脚本和依赖；只有受信任的代码可以接触这个环境。
4. 签名和发布两次使用 Build Tools 37.0.0 校验 APK、v2/v3 签名、v2.0.1 原始证书、arm64-v8a、包名及递增的版本。签名 job 只读仓库，临时签名目录在步骤结束时清理，只传递经过验证的 APK（Actions artifact 保留 1 天）。发布 job 不使用签名环境，按附件 ID 取包，复核摘要后才创建标签和 GitHub Release。
5. 先创建新标签，再创建独立的 Release 草稿并按草稿 ID 上传三份附件。三份摘要、标签指向、版本竞争与主分支均复核通过后，才把该草稿公开。工作流按仓库串行，但 GitHub 不支持跨多个 API 的原子发布：人工或其他程序仍可能并发变更。发布后若发现目标标签、附件摘要、版本或 Latest 不一致，工作流会报错，不会自动删改已有发布。
6. 成功后检查 **TronClass-Lite-版本号.apk**、**latest.json**（测试版为 **preview.json**）、**SHA256SUMS** 三个附件。工作流会比对 GitHub 返回的三个 SHA-256。清单指向该 GitHub 版本的 HTTPS 下载地址，不写回主分支、仓库中的历史包、网站或自托管更新源。

若主分支已推进、版本已存在、前一版缺少有效的 `latest.json`，或存在更新的保留标签，流程会停止。若已创建标签后上传或核对失败，先检查该标签的目标提交、草稿与已上传附件；不要覆盖、强推或自动重用标签。确认实际状态后再决定人工恢复或发布更高版本。

## 客户端验收

- 在首个带开关的正式版确认默认只读 [GitHub 正式清单](https://github.com/NielaoGanBu/usst-assistant/releases/latest/download/latest.json)。旧客户端如仍访问返回 404 的旧地址，需要手动修改更新源或覆盖安装首个带开关的正式版。
- 在「个人中心 → 关于上理助手」开启「接收测试版」。确认重启保留、自动与手动检查都选择版本码更高且匹配的候选，清单与 APK 两份摘要和包名均符合预期。关闭后旧测试提示应消失，已安装的测试版继续使用，直到新的正式版可覆盖安装。
- 测试清单除常规字段外必须声明 `applicationId=top.nyqking.tronclasslite`、`prerelease=true`、`force=false`。文件名为 `preview.json`，内容中的 `versionName`、`versionCode`、`downloadUrl` 和 `sha256` 必须分别与标签及同次 GitHub APK 附件一致。自托管时可以把自定义源直接指向兼容清单，客户端不会额外访问默认仓库。

以下命令运行离线发布测试，需 Python 3.11+、Bash、sha256sum 与 GnuPG 2.2+（Windows 使用 Git for Windows）。加密回归只用合成数据与临时口令，不需要签名权限或网络。

```bash
python3 -m unittest discover -s scripts -p 'test_github_release.py' -v
```
