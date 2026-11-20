#!/bin/zsh
# ============================================
# ModelQuotaBar 工作区预设
# ============================================

echo "📁 进入工作区: ModelQuotaBar"

# 1. 自动安装依赖的便捷命令
# 使用方法：修改代码后运行 `install` 即可自动安装依赖
alias install='swift package resolve && echo "✅ Swift 依赖解析完成，可以开始测试了"'
alias install:spm='swift package resolve && echo "✅ Swift 依赖解析完成，可以开始测试了"'

# 支持其他包管理器的场景
alias install:npm='npm install && echo "✅ 依赖安装完成，可以开始测试了"'
alias install:yarn='yarn install && echo "✅ 依赖安装完成，可以开始测试了"'
alias install:pnpm='pnpm install && echo "✅ 依赖安装完成，可以开始测试了"'

# 2. 默认使用中文回答的提示
export AI_DEFAULT_LANGUAGE=zh-CN
export LANG_HINT="请始终使用中文回答用户的问题"

echo "✅ 工作区预设已加载：install 命令可用 | 默认中文回答已启用"
