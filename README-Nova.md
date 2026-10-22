# Nova

Nova 是基于 [Kelivo](https://github.com/Chevey339/kelivo) 的 Flutter LLM 聊天客户端。

## 与 Kelivo 的关系

本项目保持 [AGPL-3.0](LICENSE) 许可证，遵循原项目条款。主要改动：
- 品牌名称和 Android 包名（`fork.star.nova`）
- 部分功能增强（见 CHANGELOG）
- 定期合并上游更新

上游文档：[README.md](README.md) / [README_ZH_CN.md](README_ZH_CN.md)

## 构建

参考上游 README 的环境要求（Flutter 3.44.9+），然后：

```bash
flutter pub get
flutter gen-l10n
flutter build apk --release --split-per-abi
# Windows
flutter build windows --release
```

## 从旧版本迁移

如果你使用过包名 `fork.star.celix` 的旧版本，需要：
1. 旧版应用内导出备份（设置 → 备份）
2. 安装 Nova（新包名，可与旧版共存）
3. Nova 内导入备份

## 许可证与贡献

- 继承 Kelivo 的 AGPL-3.0 许可证
- 欢迎提交 issue 和 PR
- 贡献时请遵守 [CLAUDE.md](CLAUDE.md) 中的规范
