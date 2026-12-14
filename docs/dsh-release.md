# 发布 DSH 插件

使用 macOS、Xcode、Node.js 22.13 及以上版本和对应的 Node 头文件 和 GitHub CLI。在仓库根目录运行 `npm ci`。只发布构建脚本生成并验证过的通用压缩包，禁止在根目录或 dsh-plugin 源码目录直接运行 npm publish。

1. 修改 dsh-plugin/package.json 的稳定版本号，并添加对应的 docs/releases/X.Y.Z.md。检查插件的 DSH 版本要求。
2. 运行 `npm run lint`、`npm run typecheck`、`npm test` 和 `npm run release:dsh`。最后一条默认只打包、检查签名和元数据，并执行 npm 发布预演。
3. 提交代码，把对应的 vX.Y.Z 标签和提交推到 GitHub。正式发布要求工作区干净且 HEAD 与远端标签一致。
4. 确认 gh 已登录项目维护者账号，使用 `npm login --registry=https://registry.npmjs.org/` 登录有权发布 dsh-agent-connect 的账号。
5. 运行 `npm run release:dsh -- --publish`，按 npm 提示完成认证。脚本创建 GitHub Release，上传插件包和 SHA256SUMS，然后将同一个文件发布到 npm 的 latest 标签，并比对两个来源的摘要。npm 处理新版本可能需要几分钟。脚本会等待官方源可见，再自动预热国内镜像。

仅发布 GitHub 下载包时使用 `npm run release:dsh -- --github-only`。此时 npm 用户仍会看到上个版本。首次发布到 npm 前，按包名安装不可用。

发布中断后，在同一标签上重新执行 `npm run release:dsh -- --publish`。已有 GitHub Release 时，脚本下载并校验该版本的原始附件，不会重新编译。已有 npm 版本的摘要不同时会停止，需核查原因并发布新版本。不要覆盖已有的 Release 附件。

## 单独预热国内镜像

当 npm 官方源的 `latest` 与 `dsh-plugin/package.json` 版本一致时，在仓库根目录运行 `npm run release:dsh -- --warm`。此命令无需登录，不构建或发布新包。

脚本检查 npmmirror 的版本列表和 `/latest`，需要时调用[同步接口](https://github.com/cnpm/cnpmcore/blob/master/docs/internal-api.md)只同步本插件。随后从镜像下载安装包并核对 npm 公布的 SHA-512 摘要。镜像任务完成后，CDN 可能仍返回旧版本。如果检查超时，可以重复执行预热命令。

## 验收

在独立 DSH 配置中按包名安装上个版本，打开「插件 → 刷新」，检查 Agent Connect 下出现期望版本。点击「更新到 X.Y.Z」并确认，检查版本、组件状态和再次刷新后的提示。按地址安装的 .tgz 不参与 DSH 的版本检查。第一次上架只有一个公开版本时，使用隔离的测试源提供前后两版验证升级流程。
