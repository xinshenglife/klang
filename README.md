# klang

klang 是一门面向底层系统开发的语言：显式优先，隐式付费。

唯一语言规范见 [docs/spec-v1.1.md](docs/spec-v1.1.md)，入门教程见 [docs/klang-tutorial.md](docs/klang-tutorial.md)。

## 目标

- **显式且可预测**：变量与 `for` 绑定必须显式写类型；`undefined` 仅作为 `var` 未初始化占位；空返回值与空载荷统一使用 `struct {}` 与 `.{}`；错误通过 `Result(T, E)` 显式传播，不可恢复错误通过 `panic` 终止。
- **底层控制能力**：基于 Zig 实现并调用 LLVM-C 后端，支持指针、结构体、切片、C ABI、内联汇编、静态库跨模块链接、DWARF 调试信息、LTO 与交叉编译目标。
- **清晰的标准库边界**：容器外层接口、迭代器组合子、字符串类型、内存分配等以纯 klang 实现并随编译器嵌入的标准库提供，编译器仅保留底层原语、布局与 ABI 支持。
- **严格对齐规范**：语言语义、工具链行为、诊断与测试始终以 `docs/spec-v1.1.md` 为唯一依据。

## 兼容性政策

- **禁止兼容旧代码，禁止保留旧语法与旧实现**。
- 不提供兼容层、迁移 shim、旧语法别名或废弃过渡期。
- 旧代码必须按最新规范直接改写；实现与文档只描述当前规范，不保留历史兼容说明。

## 怎么使用 klang

### 前置

- Zig 0.17.1 在 `PATH` 中（提供 `zig build` 与 `zig cc`）。
- 可用的 LLVM 开发库：通过 `LLVM_LIB_DIR` 指定包含 LLVM-C 库的目录；`LLVM_C_LIB` 可指定库文件名或绝对路径。

### 构建与测试

```bash
zig build                 # 构建并安装 zig-out/bin/klang
zig build test            # 运行单元测试与端到端测试
zig fmt --check src tests tools build.zig
```

### 第一个程序

`klang.mod`：

```
module github.com/klang-lang/examples/hello
version v1.0.0
```

`main.klang`：

```klang
fn main() Result(struct {}, ProcessError) {
    std.io.println("Hello, klang!")
    return .{ .ok = .{} }
}
```

```bash
klang run                 # 构建并运行
klang build               # 生成 .klang/out/ 下的产物
klang fmt -w .            # 格式化当前项目
```

仓库内示例可直接运行：

```bash
cd examples/hello
../../zig-out/bin/klang run
```

### 常用命令

| 命令 | 说明 |
|---|---|
| `klang build [-Dtarget=...] [-Doptimize=...] [-Dlto]` | 构建可执行文件或静态库 |
| `klang run [-Dtarget=...] [-Doptimize=...] [-Dlto]` | 构建并运行产物 |
| `klang test [--filter <text>] [--run <name>] [--list] [--verbose]` | 发现并运行项目中的 `test` 块 |
| `klang fmt [-d\|-w] <path>...` | 按 100 列规则格式化 `.klang` 文件 |
| `klang vet` | 对项目执行解析与类型检查，不写产物 |
| `klang doc [pkg]` | 输出项目或依赖的公开声明 |
| `klang list` | 输出模块版本与依赖树 |
| `klang get <module>@<version> [as <alias>]` | 添加依赖并刷新 `klang.lock` |
| `klang mod download` / `klang mod tidy` | 下载缺失依赖 / 清理并规范化依赖声明 |
| `klang version` | 输出版本信息 |

## 许可证

本项目采用 GNU Affero General Public License v3.0，详见 [LICENSE](LICENSE)。
