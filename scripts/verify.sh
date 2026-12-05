#!/bin/zsh
# 交付检查：测试 → 构建安装，任一步失败立即停止。
#
# 约定与 StockTerminal 一致：改完代码跑默认的 fast（测试 + debug 快速构建安装），
# 交付给用户手测；需要 release 产物时跑 full。
#
#   ./scripts/verify.sh            # fast（默认）：全量测试 → debug 构建安装
#   ./scripts/verify.sh full       # 全量测试 → release 构建安装
#   ./scripts/verify.sh test       # 只跑全量测试
#   ./scripts/verify.sh build      # 只做 release 构建安装
#
# ModelQuotaBar 的测试只有自定义执行器（`./scripts/test.sh`），全部跑完不到 1 秒，
# 没有「只跑改动涉及模块」的 affected 模式，fast 也直接跑全量。
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    cat <<'EOF'
用法：
  ./scripts/verify.sh            # fast：全量测试 + debug 构建安装
  ./scripts/verify.sh full       # 全量测试 + release 构建安装
  ./scripts/verify.sh test       # 只跑全量测试
  ./scripts/verify.sh build      # 只做 release 构建安装
EOF
}

started=$SECONDS
case "${1:-fast}" in
    fast)
        ./scripts/test.sh
        echo "▸ 测试通过，开始快速构建（debug，本地手测用）"
        CONFIGURATION=Debug ./scripts/install.sh
        ;;
    full|release)
        ./scripts/test.sh
        echo "▸ 全量测试通过，开始构建安装（release）"
        ./scripts/install.sh
        ;;
    test)
        ./scripts/test.sh
        ;;
    build)
        ./scripts/install.sh
        ;;
    -h|--help|help)
        usage
        exit 0
        ;;
    *)
        usage >&2
        exit 1
        ;;
esac
echo "✅ 完成（用时 $((SECONDS - started))s）"
