# klang

klang 是一门底层系统语言：显式优先，隐式付费。完整语言规范见 [docs/spec-v1.1.md](docs/spec-v1.1.md)。

当前仓库是 klang 工具链的里程碑 70：用 Zig 0.17.1 实现的 `klang` 命令行工具，进程内调用 LLVM-C API 完成后端优化与目标文件生成；在核心语法之上支持结构体、数组/切片、指针、`switch`、错误集/`Result`/`Optional`、`for`、结构体方法、`interface`/vtable 动态分发、整数与浮点类型转换、`comptime` 泛型函数与 `where` 静态分发、`if` 语句、文件级 `from <模块> import <文件> as <别名>`、同模块显式 import 与 `pub` 可见性、`klang.mod` 依赖声明与 `require ... as` 模块别名、`klang.lock` 与本地缓存外部模块导入、`klang get <module>@<version> [as <alias>]` 本地缓存依赖添加、浮点类型 `f16/f32/f64/f128` 与浮点字面量/算术/比较/打印、`-Dtarget`/`-Doptimize` 构建参数、`lib.klang` 静态库构建、128 位整数与错误集标签打印、数组/切片运行时越界检查、隐式数组退化、`std.mem.Allocator`/`std.heap.page_allocator` 显式分配（`alloc`/`dupe`/`realloc`/`free`）与 `std.mem.Allocator.init` 自定义分配器回调（容器分配经回调分发）、内置 `std.ArrayList(T)`（`init`/`append`/`appendSlice`/`insert`/`pop`/`orderedRemove`/`swapRemove`/`ensureTotalCapacity`/`ensureUnusedCapacity`/`resize`/`shrinkRetainingCapacity`/`clearRetainingCapacity`/`deinit`/`toOwnedSlice`/`.items`）、`undefined` 仅 `var` 未初始化占位、`struct {}` 空结构体与 `.{}` 值（无 `void` 特权类型）、函数类型 `fn(T1, T2) R` 与非捕获函数字面量/函数值调用、`Optional.unwrapOr`/`Optional.map`/`Result.map`/`Result.map_err` 组合子、捕获型闭包（按值捕获、嵌套、逃逸返回）与匿名函数自递归、泛型函数值 `f(T)`、元组类型 `(T1, T2)`、元组字面量 `(e1, e2, ...)` 与位置复合字面量 `. { e1, e2, ... }`、元组解构声明 `const (a, b) = ...`（嵌套/`_`/类型注解）与嵌套元组链式字段访问 `t.0.1`、泛型结构体（`struct(comptime T: type)`、`Box(i32)` 显式/推断字面量、嵌套与递归实例化）、泛型接口（`interface Mapper(comptime T: type)` 与 `Mapper(i32).from` 动态分发）、接口关联类型 `type Item`/`Self.Item` 静态约束绑定、`comptime fn` 编译期函数与 `comptime <expr>` 编译期求值、comptime 值参数（整型/布尔/浮点/依赖类型参数的值参数及 `[n]T` 数组长度）、结构体字段级 `pub` 与私有字段访问控制、跨包静态结构体方法 `fn Type.name(...)` / `Type.name(...)`、子包导入根包、`Interface.from` 非指针第二参数（值构造/堆拷贝）与 `Self` 非接收者位置动态分发、`build.klang` 构建脚本（`std.Build` API：`standardTargetOptions`/`addExecutable`/`installArtifact`/`linkLib`）、`extern fn` 外部函数与 C ABI 导出、内联汇编 `asm("...")`、静态库跨模块链接消费、DWARF 调试信息生成、增量编译缓存、LTO 全程序优化、依赖网络下载、语义化版本范围、Git 依赖、签名校验、并发下载、跨目标线程/任务构建运行、Windows 输出行尾统一、`std.iter.zip`/`enumerate`/`filter` 惰性迭代器与 `std.iter.toSlice` 物化（支持数组/切片/字符串、范围 `a..b`、自定义迭代器源与组合子串联，结果以 `while` + `next()` 消费）、`std.thread.spawn`/`Thread.join` 线程、`std.task.spawn`/`Task.join` 任务（join 传播 worker ok 结果）、`std.sync.Mutex` 互斥锁、`std.sync.Atomic(T)` 原子操作、`std.async.Future(T)` 与 `start`/`map`/`andThen`/`join`/`race`/`run`、`std.sync.Channel(T)` 通道、`Result.or_else`/`Result.context` 组合子（`context` 支持错误集、字符串与带 payload 错误结构上下文）、带 payload 错误结构（`tag: error{...}` + 字段）的构造/解包/打印、`std.sync.Atomic(T).cmpxchg`/`fetchAnd`/`fetchOr`/`fetchXor`、`std.sync.Mutex.tryLock`、`std.sync.Channel` 状态查询 `len`/`isEmpty`/`isClosed`、`std.sync.RwLock` 读写锁、`std.sync.Condvar` 条件变量、`std.io.println` 对结构体/元组/`Optional`/`Result` 的递归打印、`std.async.start` 与 `map`/`andThen`/`join`/`race` 线程化后台执行、`doc`/`vet`/`list`/`mod download`/`mod tidy` 命令与分组导入格式化排序。

## 里程碑表

里程碑 1-129 已完成（含 54a/54b/55a/55b/56a/56b/56c/57a/57b/57c/57d 等子里程碑）；后续计划按顺序执行，状态随完成更新。

「自动化测试」列给出各已完成里程碑对应的测试名（单元测试或端到端测试）；`zig build test` 一次运行全部测试，测试名可在 `tests/e2e.zig` 与 `src/*.zig` 中按 `test "<名称>"` 检索。

| 里程碑 | 主题 | 内容 | 自动化测试 | 状态 |
|---|---|---|---|---|
| 1 | 工具链引导 | Zig 工程与 `lexer`/`ast`/`parser`/`sema`/`codegen`/`driver`/`fmt`/`mod` 骨架，`klang build`/`run`/`version`，`main` 与 `std.io.println` 字符串输出 | `e2e: version`、`e2e: build hello emits ir and artifact`、`e2e: run hello`、`e2e: run multiple println in order`、`e2e: run string escapes` | 已完成 |
| 2 | LLVM-C 后端与核心语法 | 变量声明/赋值、算术/比较/逻辑（短路）表达式、`if`/`while`、函数调用与递归、返回路径检查 | `e2e: run arithmetic and println`、`e2e: run unsigned and small ints`、`e2e: run bool and short circuit logic`、`e2e: run functions recursion`、`e2e: run while loop sum`、`e2e: run if else chain`、`e2e: missing return error` | 已完成 |
| 3 | 结构体/数组/指针/控制流 | 命名结构体与字面量、数组 `[N]T` 与切片、`*T`/`&` 指针、`switch`（整数/区间/错误标签）、错误集/`Result`/`Optional`、`for`、接收者方法、`defer`、`break`/`continue` | `e2e: run struct fields methods and value semantics`、`e2e: run arrays slices indexing and slicing`、`e2e: run pointers and auto deref fields`、`e2e: run switch integers ranges and expression`、`e2e: run error sets result optional propagation`、`e2e: run for loops over array slice string range`、`e2e: run method sugar`、`e2e: run defer order on return`、`e2e: run defer with switch return and loop break`、`e2e: build errors for milestone 3 semantics`、`e2e: build emits struct slice and result IR` | 已完成 |
| 4 | 接口与整数转换 | `interface`、`Interface.from` 构造与 vtable 动态分发；`T.from`/`truncate`/`bitCast`/`wrap` 整数转换与范围检查 | `e2e: run interfaces vtable and dynamic dispatch`、`e2e: run integer conversions`、`e2e: build errors for milestone 4 interfaces and conversions` | 已完成 |
| 5 | 泛型与 if 语句 | `comptime T: type where T: Interface` 显式类型实参泛型函数、约束检查、按具体类型单态化与静态分发；`if` 仅作语句（表达式位置报错） | `e2e: run generic functions static dispatch and if statements`、`e2e: build errors for milestone 5 generics and if statements` | 已完成 |
| 6 | 同模块多文件 | 根目录非测试 `.klang` 合并为同一模块、`pub` 声明跨文件可见、私有访问报错、共享顶层命名空间 | `e2e: run multi-file module with pub visibility`、`e2e: build errors for private cross-file declarations`、`e2e: test command includes module pub declarations` | 已完成 |
| 7 | 自定义迭代器方法（`for` 已移除协议） | 自定义 `iterate`/`next` 方法可经 `while` 手动消费；`for` 仅接受内建迭代源，接口值与 `std.iter` 迭代器报 `is not a builtin iterable` | `e2e: run custom iterator methods with while and reject for`、`e2e: build errors for for over custom iterator types` | 已完成 |
| 8 | 文件级 import 与可见性 | `from <模块> import <文件> as <别名>` 显式文件导入、模块别名只在 `require ... as` 定义、`文件别名.<pub声明>` 访问、同模块显式 import、别名冲突/循环依赖/私有访问报错 | `e2e: run subpackage imports and pub declarations`、`e2e: build errors for subpackage private declarations`、`e2e: build errors for subpackage import resolution`、`e2e: test command includes subpackage pub declarations`、`e2e: same-module explicit from-import and alias constraints`、`e2e: import paths allow keyword and digit segments`、`e2e: cross-module circular dependency diagnostic` | 已完成 |
| 9 | 依赖与锁文件 | `klang.mod` 的 `require`（`as` 模块别名、`git`/`ref`）、本地缓存依赖与传递依赖加载（版本根布局）、多版本类型隔离、`klang.lock` 生成与校验 | `e2e: external dependency cache import and lock`、`e2e: external dependency aliases multi-version and transitive`、`e2e: external dependency errors and test command`、`e2e: multi-version imports isolate types at compile time` | 已完成 |
| 10 | 浮点支持 | `f16/f32/f64/f128` 类型、浮点字面量/算术/比较与 `println` 打印 | `e2e: run float arithmetic comparisons and println`、`sema supports float types`、`sema rejects mixed float and integer operands` | 已完成 |
| 11 | 浮点与整数类型转换 | `T.from` 浮点↔整数与浮点↔浮点范围检查（浮点→整数截断取整）、`truncate`、`bitCast`、`wrap` | `e2e: run float conversions`、`sema accepts float conversions`、`sema rejects float truncate to wider type` | 已完成 |
| 12 | 构建参数 | `-Doptimize=Debug\|ReleaseSafe\|ReleaseFast\|ReleaseSmall` 与 `-Dtarget=<arch>-<os>[-<abi>]` 交叉目标初始化与链接 | `e2e: build optimize modes and cross target` | 已完成 |
| 13 | 静态库构建 | 仅含 `lib.klang` 时生成 `.ll`/`.obj` 与 `.lib`/`.a` 静态库，不要求 `main` | `e2e: build library from lib.klang` | 已完成 |
| 14 | 128 位整数打印 | `i128`/`u128` 经 IR 辅助函数 `@klang.print.i128`/`@klang.print.u128` 逐位输出 | `e2e: run 128-bit integer println` | 已完成 |
| 15 | 工具链命令 | `klang vet`、`klang list`、`klang mod download` | `e2e: list vet and mod download commands` | 已完成 |
| 16 | from-import 格式化 | `klang fmt` 将每行 `from <模块> import <文件> as <别名>` 规范化空格（不分组、不排序） | `e2e: fmt subpackage imports idempotent and runnable`、`format from-import lines idempotent` | 已完成 |
| 17 | 错误集标签打印 | `std.io.println` 打印错误集标签名 | `e2e: run error set println` | 已完成 |
| 18 | 数组/切片越界检查 | 索引与切片运行时越界/逆序检查，失败调用 `@klang.bounds_fail` 输出 `error: index out of bounds` 并退出码 1 | `e2e: runtime array and slice bounds checks` | 已完成 |
| 19 | 显式分配器 | `std.mem.Allocator`、`std.heap.page_allocator`、`AllocError` 与 `alloc`/`free` | `e2e: run allocator alloc and free`、`sema accepts allocator alloc and free` | 已完成 |
| 20 | `undefined` 初始化 | `undefined` 仅用于 `var name: T = undefined` 未初始化占位，代码生成 `undef` | `e2e: run undefined initializer` | 已完成 |
| 21 | `klang mod tidy` | 扫描 `from`-import 的模块引用、删除未使用 `require`、规范化重写 `klang.mod` 并刷新 `klang.lock` | `e2e: mod tidy removes unused dependencies` | 已完成 |
| 22 | `f128` 打印 | `f128` 经 `fpext` 转 `double` 后 `printf` 打印 | `e2e: run f128 println` | 已完成 |
| 23 | 分配器复制与扩容 | `allocator.dupe(T, slice)` 与 `allocator.realloc(slice, n)` | `e2e: run allocator dupe and realloc` | 已完成 |
| 24 | `klang doc` | 输出当前项目（按文件分组）或依赖包（按完整逻辑名/模块别名）的声明签名；同模块支持按文件路径查询 | `e2e: doc command prints declarations`、`e2e: doc lists files and resolves dependencies only by full name or alias` | 已完成 |
| 25 | 数组隐式退化 | `[N]T` 在实参/初始化/赋值/返回/结构体字段/打印位置退化为 `[]T`/`[]const T`，u8 数组退化为 `str` | `e2e: run implicit array decay`、`sema accepts implicit array decay and rejects mismatched elements` | 已完成 |
| 26 | 内置列表 | `std.ArrayList(T)` 布局 `{ptr, len, cap, allocator}` 与 `init`/`append`/`appendSlice`/`clearRetainingCapacity`/`deinit`/`toOwnedSlice`/`.items` | `e2e: run ArrayList append and toOwnedSlice` | 已完成 |
| 27 | 列表元素插入删除 | `ArrayList` 的 `pop`、`insert`、`orderedRemove`（`llvm.memmove` 搬移） | `e2e: run ArrayList insert remove and pop` | 已完成 |
| 28 | 列表容量与删除扩展 | `ArrayList` 的 `swapRemove` 与 `ensureTotalCapacity` | `e2e: run ArrayList swapRemove and ensureTotalCapacity` | 已完成 |
| 29 | `klang get` 添加依赖 | `klang get <module>@<version> [as <alias>]` 校验本地缓存、写入 `klang.mod` 并刷新 `klang.lock` | `e2e: get adds cached dependencies with alias` | 已完成 |
| 30 | 列表容量管理 | `ArrayList` 的 `resize`、`ensureUnusedCapacity`、`shrinkRetainingCapacity` | `e2e: run ArrayList resize and capacity helpers` | 已完成 |
| 31 | 函数值与结果组合子 | 函数类型 `fn(T1, T2) R`、非捕获函数字面量/具名函数值、`Optional.unwrapOr`/`Optional.map`/`Result.map`/`Result.map_err` | `e2e: run function values and Optional Result combinators`、`sema accepts function values and Optional Result combinators` | 已完成 |
| 32 | 元组类型与迭代器组合 | 元组类型 `(T1, T2)` 与 `.0`/`.1` 访问；`std.iter.zip`/`enumerate`/`filter` 惰性迭代器 | `e2e: run std.iter zip enumerate and filter`、`sema accepts tuple types and std.iter combinators` | 已完成 |
| 33 | 元组字面量 | 元组字面量 `(e1, e2, ...)` 与位置复合字面量 `. { e1, e2, ... }` | `e2e: run tuple literals`、`sema accepts tuple literals with expected tuple type` | 已完成 |
| 34 | 位置元组与线程 | 期望元组类型上下文逐元素检查；`std.thread.spawn`/`Thread.join` 基于 `pthread` 启动与回收 OS 线程 | `e2e: run std.thread spawn and join` | 已完成 |
| 35 | 任务 spawn/join | `std.task.spawn`/`Task.join` 与 `TaskError = error{SpawnFailed}` | `e2e: run std.task spawn and join` | 已完成 |
| 36 | 互斥锁 | `std.sync.Mutex` 堆上 `pthread_mutex_t` 与 `init`/`lock`/`unlock`/`deinit` | `e2e: run std.sync Mutex with threads` | 已完成 |
| 37 | 原子类型 | `std.sync.Atomic(T)` 整数原子 `init`/`load`/`store`/`fetchAdd`/`fetchSub`/`swap`（`seq_cst`） | `e2e: run std.sync Atomic with threads` | 已完成 |
| 38 | 异步 Future | `std.async.Future(T)`、`start`/`map`/`run` 与 `AsyncError = error{AsyncFailed}` | `e2e: run std.async start map run` | 已完成 |
| 39 | 通道 | `std.sync.Channel(T)` 无界 FIFO 通道与 `init`/`send`/`receive`/`close` | `e2e: run std.sync Channel with threads` | 已完成 |
| 40 | 异步组合子 | `std.async.andThen`/`join`/`race` | `e2e: run std.async andThen join race` | 已完成 |
| 41 | Result 组合子 | `Result.or_else` 与 `Result.context` | `e2e: run Result or_else and context` | 已完成 |
| 42 | 原子比较交换 | `std.sync.Atomic(T).cmpxchg(expected, desired)` 返回 `(bool, T)` | `e2e: run Atomic cmpxchg` | 已完成 |
| 43 | 有界通道 | `std.sync.Channel(T).init(capacity)` 有界通道，队列满时 `send` 阻塞 | `e2e: run std.sync Channel bounded` | 已完成 |
| 44 | 通道非阻塞接口 | `trySend`/`tryReceive` | `e2e: run Channel trySend and tryReceive` | 已完成 |
| 45 | 原子位运算 | `std.sync.Atomic` 的 `fetchAnd`/`fetchOr`/`fetchXor`（仅整数） | `e2e: run Atomic bitwise fetch ops` | 已完成 |
| 46 | 互斥锁非阻塞加锁 | `std.sync.Mutex.tryLock()` 非阻塞加锁返回 `bool` | `e2e: run Mutex tryLock` | 已完成 |
| 47 | 通道状态查询 | `std.sync.Channel` 的 `len`/`isEmpty`/`isClosed` | `e2e: run Channel introspection` | 已完成 |
| 48 | 读写锁 | `std.sync.RwLock` 写者优先、`lockRead`/`unlockRead`/`lockWrite`/`unlockWrite`/`deinit` | `e2e: run RwLock with threads` | 已完成 |
| 49 | 递归打印 | `std.io.println` 递归打印结构体、元组、`Optional(T)`、`Result(T, E)` | `e2e: println composites`、`e2e: println rejects empty struct composite` | 已完成 |
| 50 | 异步线程化执行 | `std.async.start` 在独立 OS 线程执行 worker，`run` 等待完成并 join | `e2e: std.async.start runs worker concurrently` | 已完成 |
| 51 | 迭代器源扩展 | `std.iter.zip`/`enumerate`/`filter` 支持范围源与自定义迭代器源及流式缓冲 | `e2e: run std.iter with range and custom iterator sources` | 已完成 |
| 52 | 条件变量 API | `std.sync.Condvar` 公开条件变量（初始化、等待、通知、广播、销毁） | `e2e: run std.sync Condvar wait signal and broadcast` | 已完成 |
| 53 | 异步组合子调度 | `std.async.map`/`andThen`/`join`/`race` 后台异步调度，不阻塞调用方 | `e2e: std.async combinators run without blocking caller` | 已完成 |
| 54a | 任务结果传播 | `std.task.spawn` 接受返回 `Result(T, E)` 的 worker，`Task.join()` 返回 `Result(T, TaskError)` 并传播成功值 | `e2e: task join propagates worker result` | 已完成 |
| 54b | 任务线程池 | `std.task` 固定 4 工作线程池与环形队列调度，任务在池线程栈执行，`join` 以每任务条件变量等待 | `e2e: task thread pool runs queued tasks` | 已完成 |
| 55a | 浮点原子 | `std.sync.Atomic` 支持 f16/f32/f64 的 load/store/swap/cmpxchg 与 fetchAdd/fetchSub | `e2e: Atomic float load store fetch swap cmpxchg` | 已完成 |
| 55b | 128 位原子 | `std.sync.Atomic(i128/u128)` 原子操作（全局自旋锁串行化） | `e2e: Atomic 128-bit load store fetch swap cmpxchg` | 已完成 |
| 56a | 无换行打印 | `std.io.print(x)` 支持与 `println` 相同类型且不追加换行 | `e2e: std.io.print writes without newline` | 已完成 |
| 56b | 打印类型扩展 | 指针/接口/函数值/`Allocator`/非 u8 数组切片打印、嵌套字符串转义 | `e2e: print composites with strings arrays and allocator`、`e2e: print interface value`、`e2e: print pointer and function value` | 已完成 |
| 56c | `f128` 打印精度 | `f128` 位级转换输出 20 位小数，保留超过 double 的十进制精度 | `e2e: run f128 println precision beyond double` | 已完成 |
| 57a | 容器访问方法 | `ArrayList.get(index)`/`set(index, v)`/`first()`/`last()` | `e2e: ArrayList get set first last` | 已完成 |
| 57b | `ArrayListUnmanaged` | `ArrayListUnmanaged(T)` 核心方法（init/append/appendSlice/pop/deinit/toOwnedSlice/get/set/first/last/items） | `e2e: ArrayListUnmanaged init append pop toOwnedSlice` | 已完成 |
| 57c | 容器剩余方法 | `ArrayListUnmanaged` 的 insert/remove/ensure/resize/shrink 方法 | `e2e: ArrayListUnmanaged insert remove ensure resize shrink` | 已完成 |
| 57d | 自定义分配器 | `std.mem.Allocator` 回调布局与 `std.mem.Allocator.init(ctx, alloc, free, realloc)` 自定义分配器，分配器方法与 `ArrayList`/`ArrayListUnmanaged` 经回调分发 | `e2e: custom allocator callbacks`、`e2e: custom allocator with ArrayList`、`e2e: build errors for Allocator.init` | 已完成 |
| 58 | 错误与上下文 | 带 payload 错误结构（`tag: error{...}` + 字段）打印与组合子语义、`Result.context` 支持字符串与动态载荷结构上下文 | `e2e: payload error struct printing and semantics`、`e2e: Result.context with string context`、`e2e: build errors for Result.context context types` | 已完成 |
| 59 | 闭包与函数值 | 捕获型闭包（按值捕获、嵌套、逃逸）、匿名函数自递归、泛型函数值 `f(T)`、函数值 `%klang.fn` 统一 ABI | `e2e: capturing closures recursion and generic function values`、`sema accepts function literal capturing outer local`、`sema rejects function literal with undefined identifier`、`sema rejects assigning to captured outer local` | 已完成 |
| 60 | 元组语法扩展 | 元组解构声明（嵌套、`_` 忽略、可选类型注解）与嵌套元组链式数字字段访问 `t.0.1` | `e2e: tuple destructuring and chained field access`、`e2e: build errors for tuple destructuring`、`parse chained numeric tuple field and tuple destructuring` | 已完成 |
| 61 | 泛型扩展 | 泛型结构体、泛型接口、关联类型 `type Item`、泛型类型实参扩展 | `e2e: generic structs, generic interfaces, and associated types`、`e2e: build errors for generic types and associated types` | 已完成 |
| 62 | comptime | 通用 comptime 解释器、comptime 值参数、编译期函数 | `e2e: comptime functions, value parameters, and compile-time evaluation`、`e2e: build errors for comptime evaluation` | 已完成 |
| 63 | 模块可见性 | 字段级 `pub`、跨包静态结构体方法、子包导入根包 | `e2e: pub struct fields and private field enforcement`、`e2e: cross-package static struct methods`、`e2e: subpackage imports root package` | 已完成 |
| 64 | 接口扩展 | `Interface.from` 非指针第二参数、`Self` 非接收者位置动态分发 | `e2e: interface value construction and dynamic Self dispatch`、`sema accepts dynamic construction of Self-parameter interface` | 已完成 |
| 65 | 构建脚本 | `build.klang` 与构建系统扩展 | `e2e: build.klang directives and extra executables` | 已完成 |
| 66 | C 互操作与 ABI | 外部函数声明、C 互操作、内联汇编、跨模块 ABI、库产物跨模块链接消费 | `e2e: extern functions, inline asm, and static library consumption` | 已完成 |
| 67 | 调试信息 | DWARF 调试信息生成 | `e2e: DWARF debug info generation` | 已完成 |
| 68 | 编译优化 | 增量编译与 LTO | `e2e: incremental compilation and LTO` | 已完成 |
| 69 | 依赖网络能力 | `klang get`/`mod tidy` 联网、语义化版本范围、Git 依赖、签名校验、并发下载 | `e2e: registry downloads with semver ranges, signatures, and concurrency`、`e2e: git dependency fetch via klang get`、`semver parse compare and ranges` | 已完成 |
| 70 | 跨目标与平台 | 跨目标运行线程/任务、Windows 输出行尾统一 | `e2e: cross-target threads/tasks and Windows newline normalization` | 已完成 |
| 71 | comptime 完整化 | 解释器支持 for/switch/defer/字符串/数组/结构体、comptime 调用泛型函数、comptime 值参数用于泛型类型、任意 comptime 数组长度 | `e2e: comptime control flow and generic calls`、`e2e: comptime strings and value params`、`e2e: comptime arrays and structs`、`e2e: comptime defer cleanup` | 已完成 |
| 72 | 闭包与函数值增强 | 按引用捕获与可变捕获、捕获型闭包作为 `Allocator.init` 回调 | `e2e: closures by reference and mutable capture`（78 已完成实现） | 已完成 |
| 73 | 类型与接口边界 | 泛型实参推断、关联类型/嵌套 Self 动态分发、泛型函数体 `Self.Item`、泛型/comptime 静态方法、赋值与参数元组解构、迭代器协议泛型集成 | `e2e: generic inference static methods and nested Self dispatch`、`e2e: generic interface constraints and associated type dispatch`、`e2e: generic iterator protocol and tuple destructuring` | 已完成 |
| 74 | C 互操作与底层能力 | extern 可变参数/结构体 C ABI/函数值/方法、内联汇编操作数、内部函数跨模块 ABI、完整 DWARF 调试信息 | `e2e: extern variadic functions`、`e2e: C ABI structs extern function values and asm operands`、`e2e: internal klang function ABI across modules`、`e2e: DWARF debug info generation` | 已完成 |
| 75 | 标准库与运行时增强 | `std.iter` 组合子扩展、容器/字符串/IO/时间/网络、线程任务异步增强、wasm/freestanding 限制 | `e2e: std.iter map take and skip`、`e2e: std.iter reductions string time containers and target restrictions` | 已完成 |
| 76 | 泛型接口约束与关联类型动态分发 | `where T: GenericIface(args)` 泛型接口约束；接口关联类型 `Self.Item` 动态分发；动态接口值运行时具体类型/vtable 校验 | `e2e: generic interface constraints and associated type dispatch` | 已完成 |
| 77 | 迭代器协议泛型化与元组解构扩展 | 泛型接口/关联类型参与 `for` 检查；赋值位置与函数参数位置元组解构（嵌套、`_`、可选类型注解） | `e2e: generic iterator protocol and tuple destructuring` | 已完成 |
| 78 | 闭包按引用捕获与可变写回 | 逃逸闭包共享捕获状态；捕获变量赋值写回；捕获型闭包作 `Allocator.init` 回调 | `e2e: closures by reference and mutable capture` | 已完成 |
| 79 | C ABI 结构体、extern 函数值与内联汇编操作数 | 结构体 C ABI 布局保证与 `extern fn` 参数/返回结构体；extern fn 作函数值/方法；`asm` 输入/输出操作数 | `e2e: C ABI structs extern function values and asm operands` | 已完成 |
| 80 | comptime 泛型值参数与任意数组长度表达式 | comptime 值参数用于泛型结构体/接口声明；数组长度支持任意 comptime 表达式 | `e2e: comptime value params in generic types and array lengths` | 已完成 |
| 81 | 字符串搜索/裁剪与列表反转 | `std.string.indexOf`/`contains`/`trim`；`ArrayList`/`ArrayListUnmanaged` 的 `reverse` | `e2e: string search trim and list reverse` | 已完成 |
| 82 | Optional/Result 组合子 | `Optional.isSome`/`isNone`/`mapOr`；`Result.isOk`/`isErr`/`unwrapOr`/`toOptional` | `e2e: optional and result combinators` | 已完成 |
| 83 | `std.iter` 查找组合子 | `std.iter.find`/`position`/`last`/`nth` | `e2e: std.iter find position last and nth` | 已完成 |
| 84 | 高精度时间与任务完成状态 | `std.time.nanoTimestamp`/`millis`；`Task.isDone` | `e2e: time nanosecond timestamps and task completion` | 已完成 |
| 85 | Git 浅克隆与子模块拉取 | `git clone --depth 1 --recurse-submodules --shallow-submodules`、浅克隆下 ref 拉取回退、递归清理 `.git`、`klang.mod` 保留 URL 中 `//` | `e2e: git shallow clone with submodules` | 已完成 |
| 86 | 传递依赖版本范围解析 | 解析依赖包 `klang.mod` 中的语义化版本范围并写入锁文件；离线构建优先复用 `klang.lock` 中满足范围的版本 | `e2e: transitive dependency version ranges` | 已完成 |
| 87 | 注册表版本列表签名校验 | 拉取 `/versions` 后强制拉取 `/versions.sig` 并用 `KLANG_REGISTRY_PUBKEY` 校验 Ed25519 签名，失败报错 | `e2e: registry dependency download and version ranges` | 已完成 |
| 88 | comptime 本地常量传播 | 不可变局部 `const` 的 comptime 可求值初始化结果可用于后续 `comptime` 表达式、数组长度与编译期下标；可变运行时变量仍报 `not a compile-time constant` | `e2e: comptime local const evaluation` | 已完成 |
| 89 | 传递依赖版本冲突求解与最小版本选择 | 合并传递依赖对同一模块的版本约束：精确版本与范围共同满足时合并，多范围取满足全部约束的最低版本，无共同版本报 `dependency conflict`；根项目显式多版本隔离保留 | `e2e: transitive dependency version conflict`、`e2e: dependency conflict resolution minimal version` | 已完成 |
| 90 | comptime 可变局部变量常量传播 | 局部 `var` 初始化值编译期可求值时可用于 comptime 表达式/数组长度，赋值、取可变地址或被闭包捕获后失效并报 `not a compile-time constant` | `e2e: comptime local const evaluation` | 已完成 |
| 91 | comptime 赋值常量传播 | 简单赋值右值编译期可求值且变量未被取址/捕获时更新常量值（支持 `x = x + 1` 链式传播）；运行时赋值使常量失效；取址/捕获后失效 | `e2e: comptime assignment propagation` | 已完成 |
| 92 | comptime 复合赋值常量传播 | `+=`/`-=`/`*=`/`/=`/`%=` 在变量常量值有效且右值编译期可求值时计算结果并更新常量值；运行时右值使常量失效 | `e2e: comptime compound assignment propagation` | 已完成 |
| 93 | comptime 聚合字段/索引赋值传播 | 结构体字段与数组索引的简单/复合赋值、嵌套路径与元组解构赋值在路径与右值编译期可求值时更新局部变量常量值；运行时右值使常量失效 | `e2e: comptime aggregate field index propagation` | 已完成 |
| 94 | comptime 不可变捕获常量求值 | 闭包捕获外层不可变局部 `const` 时保留 comptime 常量值，闭包内 `comptime` 表达式与数组长度可求值；捕获可变变量仍使常量失效并报 `not a compile-time constant` | `e2e: comptime immutable capture evaluation` | 已完成 |
| 95 | 用户态栈切换协程 | `std.coroutine.start(worker, args)` 返回 `Result(Coroutine, CoroutineError)`，`Coroutine.resume()`/`isDone()` 与 `std.coroutine.yield()` 基于 Windows Fiber 实现栈切换；非法 worker 参数报错 | `e2e: user-space stackful coroutine` | 已完成 |
| 96 | comptime 捕获可变变量只读常量传播 | 闭包捕获外层可变局部变量时保留当前常量值用于只读 comptime 求值；外层或闭包内赋值后常量失效并报 `not a compile-time constant` | `e2e: comptime captured mutable read propagation` | 已完成 |
| 97 | 协程多实例交替调度与嵌套恢复 | 多个独立协程可交错 `resume`/`yield` 且 `isDone` 状态互不干扰；协程内启动并恢复嵌套协程后能正确回到外层调度 | `e2e: coroutine multi-instance and nested resume` | 已完成 |
| 98 | comptime 取址后变量只读常量传播 | 取可变地址时保留当前常量值供只读 comptime 求值；通过指针赋值、变量赋值或运行时调用后 escaped 变量常量失效并报 `not a compile-time constant` | `e2e: comptime address-taken read propagation` | 已完成 |
| 99 | comptime 取址后赋值传播 | 变量取可变地址后，对变量自身的编译期可求值简单/复合赋值仍更新常量值；指针写入或运行时调用后常量失效并报 `not a compile-time constant` | `e2e: comptime address-taken assignment propagation` | 已完成 |
| 100 | POSIX 协程后端 | 非 Windows 目标使用 `getcontext`/`makecontext`/`swapcontext` 实现用户态栈切换协程，支持多协程与嵌套恢复；已通过 `x86_64-linux-gnu` 交叉构建与 WSL 运行验证 | `e2e: posix coroutine backend cross build` | 已完成 |
| 101 | comptime 字符串标准库求值 | comptime 解释器支持 `std.string.eql`/`startsWith`/`endsWith`/`contains`/`trim`，字符串常量可用于 comptime 表达式与数组长度；非法参数报错 | `e2e: comptime std string functions` | 已完成 |
| 102 | comptime `std.iter.count` 求值 | comptime 解释器支持对字符串与数组常量调用 `std.iter.count`，结果可用于 comptime 表达式与数组长度；非法参数报错 | `e2e: comptime std iter count` | 已完成 |
| 103 | comptime `std.iter` 归约组合子求值 | comptime 解释器支持对数组/字符串常量与命名纯函数调用 `std.iter.any`/`all`/`fold`（短路与归约），结果可用于 comptime 表达式与数组长度；非法参数报错 | `e2e: comptime std iter reductions` | 已完成 |
| 104 | comptime `std.iter` 整数范围源 | comptime `std.iter.count`/`any`/`all`/`fold` 支持整数范围 `a..b`（左闭右开）源，结果可用于 comptime 表达式与数组长度；非整数边界报错 | `e2e: comptime std iter range source` | 已完成 |
| 105 | `x86_64-linux-musl` 协程汇编后端 | `-Dtarget=x86_64-linux-musl` 下 `std.coroutine` 使用内嵌 x86_64 汇编上下文切换（`klang_ctx_switch`/`klang_ctx_entry`），不再引用 `getcontext`/`makecontext`/`swapcontext`；支持多协程交替与嵌套恢复，已通过交叉构建与 WSL 运行验证 | `e2e: musl coroutine backend cross build` | 已完成 |
| 106 | `aarch64-linux-musl` 协程汇编后端 | `-Dtarget=aarch64-linux-musl` 下 `std.coroutine` 使用内嵌 aarch64 汇编上下文切换（保存/恢复 `x19`-`x30`/`sp`/`d8`-`d15`，`klang_ctx_entry` 经 `x19` 状态与 `x20` trampoline 进入协程），不再引用 ucontext 符号；已通过交叉构建与 IR 断言验证 | `e2e: aarch64 musl coroutine backend cross build` | 已完成 |
| 107 | `riscv64-linux-musl` 协程汇编后端 | `-Dtarget=riscv64-linux-musl` 下 `std.coroutine` 使用内嵌 riscv64 汇编上下文切换（保存/恢复 `s0`-`s11`/`ra`/`sp`/`fs0`-`fs11`，`klang_ctx_entry` 经 `s0` 状态与 `s1` trampoline 进入协程），LLVM 目标机配置 `generic-rv64` + `+m,+a,+f,+d,+c` 匹配 zig cc 的 lp64d ABI，不再引用 ucontext 符号；已通过交叉构建与 IR 断言验证 | `e2e: riscv64 musl coroutine backend cross build` | 已完成 |
| 108 | `x86-linux-musl` 协程汇编后端 | `-Dtarget=x86-linux-musl` 下 `std.coroutine` 使用内嵌 i386 汇编上下文切换（保存/恢复 `ebx`/`esi`/`edi`/`ebp`/`esp`/`eip`，`klang_ctx_entry` 经 `esi` 状态与 `edi` trampoline 进入协程），`calloc` 声明与调用按 32 位指针宽度生成 `i32` 参数，不再引用 ucontext 符号；已通过交叉构建与 IR 断言验证 | `e2e: x86 musl coroutine backend cross build` | 已完成 |
| 109 | `arm-linux-musl` 协程汇编后端 | `-Dtarget=arm-linux-musl` 映射为 `arm-linux-musleabihf`（硬浮点 ABI），`std.coroutine` 使用内嵌 ARM 汇编上下文切换（保存/恢复 `r4`-`r11`/`sp`/`lr`/`d8`-`d15`，`klang_ctx_entry` 经 `r4` 状态与 `r5` trampoline 进入协程），LLVM 目标机配置 `generic` + `+vfp3,+d16,+thumb2,+neon`，不再引用 ucontext 符号；已通过交叉构建与 IR 断言验证 | `e2e: arm musl coroutine backend cross build` | 已完成 |
| 110 | `x86_64-macos` 协程汇编后端 | `-Dtarget=x86_64-macos` 下 `std.coroutine` 使用内嵌 x86_64 汇编上下文切换（Mach-O 符号 `_klang_ctx_switch`/`_klang_ctx_entry`，64 字节上下文，保存/恢复 `rbx`/`rbp`/`r12`-`r15`/`rsp`/`rip`，`klang_ctx_entry` 经 `r12` 状态与 `r13` trampoline 进入协程），不再引用 ucontext 符号；已通过交叉构建与 IR 断言验证 | `e2e: x86_64 macos coroutine backend cross build` | 已完成 |
| 111 | `aarch64-macos` 协程汇编后端 | `-Dtarget=aarch64-macos` 下 `std.coroutine` 使用内嵌 aarch64 汇编上下文切换（Mach-O 符号 `_klang_ctx_switch`/`_klang_ctx_entry`，256 字节上下文，保存/恢复 `x19`-`x28`/`x29`/`x30`/`sp`/`d8`-`d15`，`klang_ctx_entry` 经 `x19` 状态与 `x20` trampoline 进入协程），不再引用 ucontext 符号；已通过交叉构建与 IR 断言验证 | `e2e: aarch64 macos coroutine backend cross build` | 已完成 |
| 112 | `main` 返回 `Result(struct {}, ProcessError)` | 按 spec 入口规则只允许 `fn main() Result(struct {}, ProcessError)`（里程碑 115 起不再允许 `fn main() struct {}`）；内置 `ProcessError { tag: error{Usage, NotFound, Io, Failed}, code: u8, message: []const u8 }`；`Result` 入口必须显式返回 `return .{ .ok = .{} }`（退出码 0），末尾未返回与裸 `return` 均报错，`.err` 在 defers 后按 `error: <Tag>: <message>` / `error: <Tag>` 输出到 stderr，退出码取 `code`（0 归一为 1）；领域错误在入口显式映射；非法签名报错 | `e2e: main Result ok exits zero`、`e2e: main ProcessError prints stderr and maps exit code` | 已完成 |
| 113 | 强制无类型推断 | `var`/`const` 值绑定、`for` 元素/索引绑定必须显式写类型，`_` 与省略类型报错；元组解构必须带类型注解；解析器内部模式绑定标记 `synthetic`；支持 `Thread`/`Task`/`Coroutine`/`std.iter.iterator`/`Future`/`Atomic`/`Channel`/`ArrayList` 等内置类型名标注；批量补齐测试、示例与 spec 示例的类型标注 | `e2e: declarations and for bindings require explicit types` | 已完成 |
| 114 | 移除 `void` 特权类型与 `undefined` 限制 | 语言层删除 `void` 类型与 `void` 值，无返回值、`Result` 空载荷、`main` 签名统一用 `struct {}` 与 `.{}`（`const v: struct {} = .{}`、`return .{ .ok = .{} }`）；`undefined` 仅允许 `var name: T = undefined` 未初始化占位，其他位置报错；格式化器保持 `struct {}` 单行输出 | `sema accepts empty struct value and rejects void type and value`、`sema rejects undefined outside var uninitialized placeholder`、`e2e: run empty struct value and reject void and undefined misuse` | 已完成 |
| 115 | 入口只允许 `fn main() Result(struct {}, ProcessError)` | 移除 `fn main() struct {}` 合法入口；非该签名统一报 `main must return 'Result(struct {}, ProcessError)'`；全部 e2e 测试、示例、格式化测试及 `build.klang` 主函数改为显式返回 `.ok = .{}`，主函数内 `.err` 裸 `return` 改为 `return .{ .ok = .{} }`；同步更新 `docs/spec-v1.1.md` | `sema validates main Result return type`、`e2e: main Result ok exits zero`、`e2e: main ProcessError prints stderr and maps exit code` | 已完成 |
| 117 | 禁止内部作用域变量遮蔽 | 内部作用域不得声明与任何外部作用域同名的变量（含函数参数、`for` 绑定、`switch` 捕获、闭包参数），报 `redeclaration of '<name>' in inner scope is not allowed`；同作用域重复声明报 `redefinition of '<name>'`；对已声明 `var` 的重新赋值（含内部作用域赋值）合法 | `sema rejects shadowing outer variables while allowing reassignment`、`e2e: reassignment is allowed but inner redeclaration rejected` | 已完成 |
| 116 | import 路径引号化 | `import` 路径（完整模块路径与别名）统一写成双引号字符串字面量，分组导入每项同样加引号；无引号路径报 `expected import path string literal`，空串报 `import path must not be empty`，含转义序列报 `import path must not contain escape sequences`；路径段支持关键字与数字开头；规范、解析器、格式化与全部测试示例同步更新 | `parse import requires string literal path`、`parse import statements and dotted types`、`lex import keyword`、`format sorts grouped imports idempotent`、`e2e: quoted import paths allow keyword and digit segments` | 已完成 |
| 118 | 标准库 prelude 与未初始化检查 | 新增 `src/std/prelude.klang` 以 `pub fn Result(...) type` / `pub fn Optional(...) type` 和 `union(enum)` 定义 `Result`/`Optional`，解析器/语义支持 `union(enum)` 与 `type` 函数返回，编译器 lowering 为内建泛型；实现 `undefined` 变量的路径敏感读取前初始化检查；规范对齐动态接口显式构造/静态 `where` 结构化匹配及迭代器结构协议 | `sema accepts standard library type functions and union(enum)`、`sema enforces definite initialization for undefined variables`、`e2e: run user type function and standard library Result/Optional`、`e2e: reading uninitialized variable is rejected` | 已完成 |
| 119 | `enum` / `union` / `union(enum)` 实现 | 词法器将 `enum`/`union` 设为保留字；解析器支持 `enum`（可带底层整数类型与显式值）、无标签 `union`、带标签 `union(enum)`（可带标签底层类型）及内联类型表达式；语义实现字段/变体校验、值范围与重复检查、枚举 `==`/`!=`、`Color.red` 与 `.red` 简写、`toInt`/`fromInt`、`switch` 穷尽与 `as` 载荷捕获（单元变体禁止捕获）、带标签联合字段读取运行期标签校验与字段赋值切换标签、递归检测；代码生成实现枚举整型 lowering、`union` 共享存储与 `union(enum)` `{tag, payload}` 布局、字段读写/标签切换、`fromInt` 比较链、枚举打印 `EnumName.field` 与运行期失败走 panic 输出 `panic: invalid union field access`；同步更新 spec、教程与本文档 | `e2e: run enum declaration switch and conversions`、`e2e: reject duplicate or out of range enum values`、`e2e: run untagged union literal field access and layout`、`e2e: reject invalid union literal and switch on untagged union`、`e2e: run tagged union construction switch field access and layout`、`e2e: reject invalid tagged union literals captures and field access`、`e2e: lex keywords and identifiers`、`e2e: lex rejects invalid character` | 已完成 |
| 120 | `panic` 与三层错误模型 | 新增内建 `panic(message)`，接受字符串或字节切片并返回 `struct {}`；显式 panic 与数组/切片越界或逆序、移位量越界、整数加减乘与取负溢出、除零/取余零、有符号 `minInt / -1`、非法接口值、非法联合字段访问统一向 stderr 输出 `panic: <message>`（stdout 先刷新并重定向到 stderr）再调用 `abort()` 异常终止，不执行 `defer`、不可捕获、不转换为 `Result`；`Result(T, E)` 继续承载可恢复错误并由调用方显式传播；同步更新 spec、教程与本文档 | `e2e: explicit panic prints stderr and aborts`、`e2e: runtime panic on overflow division and bounds`、`e2e: reject invalid panic calls` | 已完成 |
| 121 | 三层断言 | 按归属拆分三层断言并禁止混用：语言内建 `unreachable` 仅可作独立语句或 `switch` 分支体，执行到即 panic 并 abort，且满足控制流终止检查；标准库 `std.assert(cond, msg)` 校验布尔条件与字符串/字节切片消息，失败走同一 panic 路径，成功继续执行；`std.testing.expectEq(a, b)` 支持整数/浮点/布尔/枚举/字符串/`u8` 切片比较，返回 `Result(struct {}, TestError)`（`TestError = error{ExpectFailed}`），失败只返回 `.err = .ExpectFailed` 不 panic 不输出；同步更新规范与教程 | `e2e: unreachable panics at runtime`、`e2e: std.assert panics on false condition`、`e2e: std.testing.expectEq reports mismatch without panic`、`e2e: reject invalid assert calls`、`e2e: fmt formats unreachable and assert calls` | 已完成 |
| 122 | 标准库字符串类型 `String` / `Text` / `CharsIterator` | 在 `std.string` 模块新增三个内建结构体类型与一个错误集：`String`（拥有的可变字节缓冲区，私有字段 `bytes`/`cap`/`allocator`，`init`/`fromBytes` 复制字节返回 `Result(String, AllocError)`，`append` 按倍增策略扩容，提供 `asSlice`/`len`/`capacity`/`isEmpty`/`asText`/`charCount`/`isValidUtf8`/`deinit`，不保证 UTF-8）、`Text`（保证合法 UTF-8 的不可变视图，`from` 严格校验返回 `Result(Text, Utf8Error)`，提供 `asSlice`/`byteLen`/`charCount`/`isEmpty`/`charAt`/`sliceChars`/`chars`）、`CharsIterator`（`chars()` 返回的自定义码点迭代器，`next() → Optional(u32)`，不是切片也不是 `std.iter` 通用迭代器）、`Utf8Error = error{InvalidUtf8}`；字段访问与结构体字面量构造被拒；同步更新 spec 与教程 | `e2e: std.string.String owned buffer utf8 basics`、`e2e: std.string.Text utf8 validation and traversal`、`e2e: reject invalid std.string struct usage` | 已完成 |
| 124 | 测试功能规范 v1.0 | 新增 `test` 关键字与顶层 `test "<名称>" [ (t: *std.testing.T) ] { ... }` 块（无宏/属性，`std.testing` 断言返回 `Result(struct {}, TestError)` 不 panic，`TestError = error{ExpectFailed, UnexpectedError}`）；`expectEq`/`expectNe` 支持基础类型/错误集/字符串与字节切片/切片/数组/结构体/`union(enum)`/`Result`/`Optional` 结构化等价；提供 `expectTrue`/`expectFalse`/`expectOk`/`expectErr`/`expectSome`/`expectNone`/`all`/`unwrapOk` 与 `std.testing.T`/`TestFailure`（message/file/line/col，调用点自动填入）；`klang test` 发现项目 `*_test.klang`、`test/` 与源码内嵌 `test` 块并按相对路径排序运行，支持 `--filter`/`--run`/`--list`/`--verbose` 与新输出格式，失败退出码 1、空选择 `no tests found` 退出 0、参数错误退出 2，不捕获 panic；`klang build` 忽略测试代码，`klang fmt` 格式化 `test` 块；同步更新规范、教程与本文档 | `e2e: test discovery and pass`、`e2e: test blocks collect failures with t`、`e2e: test builtins all and unwrapOk`、`e2e: test structural equality`、`e2e: test cli flags`、`e2e: test visibility rules`、`e2e: test build ignores test blocks`、`e2e: test syntax and semantic diagnostics`、`e2e: test panic is not captured`、`e2e: fmt formats test blocks` | 已完成 |
| 125 | import 规则收敛与工具链对齐 | 拒绝 `from` 作为文件/模块别名与路径内空白；支持路径含 `as`/`import`/数字段并校验 `.`/`..`/空段；`pub extern fn` 计入 `pub` 冲突集合；增加模块别名直接访问成员诊断与依赖方不可见根别名测试；跨模块循环在多版本共存时输出 `module@version` 标签；`klang doc` 按文件分组且依赖仅匹配完整逻辑名/模块别名；`klang list` 递归展开依赖树并去重循环/缺失缓存；`klang get` 首次 `as` 报错帮助提示、旧 `src/` 缓存与锁哈希失配提示；`klang.mod` require 行号诊断；`klang fmt` 对非法/不完整 from-import 返回诊断；同步规范/教程/README/AGENTS | `e2e: from-import path and alias validation`、`e2e: same-module files may share pub declaration names`、`e2e: pub extern fn participates in module pub declaration conflicts`、`e2e: module alias cannot access members directly`、`e2e: dependency modules cannot see root module aliases`、`e2e: versioned module cycle diagnostic`、`e2e: legacy src cache layout migration hint`、`e2e: get first require alias hint`、`e2e: doc lists files and resolves dependencies only by full name or alias`、`e2e: list expands dependency tree with aliases and deduplicates cycles`、`e2e: fmt diagnoses malformed from-import lines`、`parse import paths with keyword and digit segments`、`format from-import lines idempotent`、`reject invalid klang.mod dependency declarations` | 已完成 |
| 123 | 文件级模块与 import 规则 v1.0 | import 语法统一为 `from <模块> import <文件> as <文件名>`（`<模块>` 为 `self`/模块别名/完整模块逻辑名，旧 `import "path"` 与分组报错）；同模块也需显式 `from self import`，`pub` 声明经 `文件别名.声明` 访问、非 `pub` 仅文件内可见；文件级命名空间与符号按文件改写、别名冲突检测、同模块文件循环 `circular import dependency` 与跨模块 `circular module dependency`；`klang.mod` 移除 `alias` 块，模块别名只在 `require ... as` 定义并校验首次默认版本/第二次必须 `as`/唯一性/非最后一段/非关键字/非 `self`；依赖缓存只认版本根目录；`klang fmt` 规范化 from-import；同步更新 spec、教程与全部测试 | `e2e: same-module explicit from-import and alias constraints`、`e2e: import paths allow keyword and digit segments`、`e2e: multi-version imports isolate types at compile time`、`e2e: cross-module circular dependency diagnostic`、`parse klang.mod require module aliases`、`reject invalid klang.mod dependency declarations`、`parse from-import statements and dotted types`、`parse import paths with keyword and digit segments`、`format from-import lines idempotent` | 已完成 |
| 126 | `std.Build` 完整宿主 API、格式化 100 列折行、`std.iter.toSlice` 与规范状态对齐 | `build.klang` 实现 `std.Build` 宿主模型（`standardTargetOptions`/`addExecutable`/`installArtifact`/`linkLib`、target triple 经 argv 传入、生成宿主构建脚本、内部 `@klang-build` 注册协议、未知方法与重复/未安装产物等诊断、静态库链接迁移）；`klang fmt` 实现 100 列确定性折行（顶层逗号/二元运算符后优先、续行缩进 +4、豁免 from-import 与不可切分 token、幂等）；新增 `std.iter.toSlice(allocator, it)` 消费迭代器并返回 `Result([]T, AllocError)`（动态扩容、耗尽语义、分配失败清理）；补齐 `enum`/`union`/`union(enum)` 打印；修正规范中 `R-CLI-001`（`mod download` 联网）、`R-BUILD-002`、`R-FMT-001`、`R-STD-002` 状态与 §15.1 差距表 | `e2e: build.klang uses std.Build api`、`e2e: reject invalid build.klang signature`、`e2e: reject duplicate and uninstalled build artifacts`、`e2e: std.iter.toSlice collects values and exhausts iterator`、`e2e: reject invalid std.iter.toSlice arguments`、`e2e: println prints enum and union`、`e2e: fmt wraps long lines to 100 columns idempotently`、`format wraps lines to 100 columns idempotently` | 已完成 |
| 127 | `std.iter.Iterator(T)` 类型标注与按元素类型初始化校验 | 变量声明支持 `var it: std.iter.Iterator(i32) = ...`：按元素类型 `T` 校验初始化值的具体迭代器类型并绑定为具体迭代器结构体，继续兼容旧迭代器类型别名；补齐泛型实参数量错误、元素类型不匹配（`abstract type 'std.iter.Iterator(i32)' cannot be initialized with 'std.iter.Iterator(i64)'`）、非迭代器初始化、`undefined` 禁止（`undefined is not allowed for abstract type 'std.iter.Iterator(i32)'`）与 `for` 拒绝诊断；更新 spec R-STD-006/R-STD-007 状态为冻结并清空 §15.1 实现中列表 | `e2e: std.iter.Iterator annotation and toSlice materialization`、`e2e: reject mismatched abstract type initializer` | 已完成 |
| 128 | 规范验收标注对齐与拒绝路径补测试 | 清理 `docs/spec-v1.1.md` 中全部 70 处历史「（待新增）」验收标注，并校正 37 处与真实测试名不一致的既有引用；新增 `e2e: reject unsupported language constructs` 覆盖块注释、`errdefer`、接口方法体与非法 `where` 约束目标；全量自动化测试 467/467 通过 | `e2e: reject unsupported language constructs`、`spec rule format is machine checkable` 与既有全部 e2e/单元测试 | 已完成 |
| 129 | 按原待新增清单补齐缺失拒绝行为与测试 | 新增 `e2e: reject negative sleep duration`（负字面量编译期报错 `std.time.sleep duration must be non-negative`，运行期负值 panic）；新增 `e2e: reject invalid error payload struct`（`Result` 错误载荷结构体必须含 error set 类型的 `tag` 字段）；新增 `e2e: reject interface construction from temporary address`（`Interface.from(T, &临时值)` 报 `cannot construct interface from temporary value by pointer`）；同步 spec 验收引用并保持全量测试通过 470/470 | `e2e: reject negative sleep duration`、`e2e: reject invalid error payload struct`、`e2e: reject interface construction from temporary address` | 已完成 |

## 怎么跑

前置：Zig 0.17.1 在 `PATH` 中（提供 `zig build` 与 `zig cc`）；LLVM 开发文件可用（`LLVM_LIB_DIR` 指向含 LLVM-C 库的目录；Windows 默认 `C:\Users\hello\scoop\apps\llvm\current\lib` 并链接 `LLVM-C.lib`、安装 `LLVM-C.dll`；Linux 默认 `/usr/lib/x86_64-linux-gnu`、macOS 默认 `libLLVM-C.dylib`，可用 `LLVM_C_LIB` 指定库文件名或绝对路径，如 `LLVM_LIB_DIR=/usr/lib/x86_64-linux-gnu LLVM_C_LIB=libLLVM.so.22.1 zig build test`）。

```bash
zig build                 # 构建并安装 zig-out/bin/klang（Windows 同时安装 LLVM-C.dll）
zig build test            # 运行单元测试 + CLI 端到端测试 + 工具单测（示例、跨目标矩阵、打包）
zig build package         # 生成 dist/klang-0.1.0-dev-<os>-<arch>.tar 与 .sha256
zig fmt --check src tests tools build.zig
```

试跑示例（也可在对应目录执行 `../../zig-out/bin/klang run`）：

```bash
cd examples/hello
../../zig-out/bin/klang run          # 输出 Hello, klang!
cd ../generics && ../../zig-out/bin/klang run        # 输出 5 / 14
cd ../errors && ../../zig-out/bin/klang run          # 输出 42 / Empty / 5 / 0
cd ../concurrency && ../../zig-out/bin/klang run     # 输出 42 / 10 / ok
```

发布打包：`zig build package` 生成 `dist/klang-0.1.0-dev-<os>-<arch>.tar` 及对应 `.sha256`（归档含 `bin/klang(.exe)`、存在时的 `LLVM-C.dll`、`README.md`、`AGENTS.md`、`docs/spec-v1.1.md`、`examples/` 与 `VERSION`）；`zig build test` 会运行示例端到端测试（默认、`-Dlto`、`-Doptimize=ReleaseFast` 三种构建）、跨目标特性矩阵（`x86_64-linux`/`aarch64-linux`/`x86-linux`/`x86_64-windows`）与打包归档单元测试（含缺失二进制失败路径）。

## 命令

| 命令 | 说明 |
|---|---|
| `klang version` | 输出版本 `klang 0.1.0-dev` |
| `klang build [-Dtarget=...] [-Doptimize=...] [-Dlto]` | 读取当前目录 `klang.mod`、根目录与子目录全部非测试 `.klang` 文件（目录只是文件路径，不再构成子包）；含 `main.klang` 时生成 `.klang/out/<name>.ll`、`.obj` 并链接为可执行文件；仅含 `lib.klang` 时生成 `.klang/out/<name>.ll`、`.obj` 与静态库 `<name>.lib`（Windows）或 `<name>.a`；支持 `Debug`/`ReleaseSafe`/`ReleaseFast`/`ReleaseSmall` 与交叉目标（如 `aarch64-linux`、`x86_64-windows`） |
| `klang run [-Dtarget=...] [-Doptimize=...] [-Dlto]` | 构建并运行产物，透传退出码 |
| `klang test [--filter <text>] [--run <name>] [--list] [--verbose] [-Dtarget=...] [-Doptimize=...] [-Dlto]` | 发现项目全部 `test` 块（`*_test.klang`、`test/` 与源码内嵌），按相对路径排序编译运行；输出 `running N tests`、`test "<name>" ... ok|FAILED`、失败详情与 `P passed, F failed`；失败退出码 1；`--list` 仅列出，`--filter` 子串筛选，`--run` 精确运行，`--verbose` 打印开始行；过滤后无测试输出 `no tests found` 退出 0 |
| `klang get` | 校验本地缓存并生成/更新 `klang.lock`；设置 `KLANG_REGISTRY` 时联网下载缺失依赖并解析语义化版本范围 |
| `klang get <module>@<version> [as <alias>]` | 校验本地缓存或从注册表下载（含版本范围解析）、写入 `klang.mod` 依赖并刷新 `klang.lock` |
| `klang doc [pkg]` | 无参数按 `file <相对路径>` 分组输出当前项目声明；带参数时依赖包只匹配 `klang.mod` 完整模块逻辑名或 `require ... as` 模块别名（不再接受最后一段简写），同模块按文件路径（如 `net/tcp`，不含 `.klang`）输出该文件声明 |
| `klang vet` | 对当前项目与依赖执行解析与类型检查，不写产物 |
| `klang list` | 输出模块版本与递归依赖树（逐层缩进、保留 `as` 模块别名）；已展开的 `module@version` 与循环不再重复展开，缓存缺少清单时停止该分支 |
| `klang mod download` | 校验本地依赖缓存、联网下载缺失依赖并更新 `klang.lock` |
| `klang mod tidy` | 扫描项目 from-import 的模块引用，删除未使用的 `require`，规范化重写 `klang.mod`，解析版本范围并刷新现有依赖缓存与 `klang.lock`；不会自动添加源码中缺失的 `require`（用 `klang get` 添加） |
| `klang fmt [-d\|-w] <path>...` | 默认输出格式化结果；`-d` 输出 diff 且有改动时退出码 1；`-w` 写回；目录会递归处理 `.klang` 文件；最大行宽 100 列，超宽表达式/参数列表按确定性规则在顶层逗号或二元运算符后折行（续行缩进 +4 空格，保持幂等） |

根目录 `build.klang` 会在 `klang build`/`klang run` 前作为独立 klang 宿主程序编译运行（不纳入模块源文件），入口为 `pub fn build(b: *std.Build) struct {}`，常用写法：

```klang
pub fn build(b: *std.Build) struct {} {
    const target: std.Build.Target = b.standardTargetOptions(.{})
    const app: std.Build.Artifact = b.addExecutable(.{ .name = "app", .root_source_file = "main.klang", .target = target })
    b.installArtifact(app)
    b.linkLib(".klang/out/mylib.lib")
}
```

`b.standardTargetOptions(.{})` 返回遵循 `-Dtarget` 或宿主默认目标的 `std.Build.Target`；`b.addExecutable` 注册可执行产物；`b.installArtifact` 将产物安装到 `.klang/out/<name>.*`；`b.linkLib(path)` 追加静态库链接路径。变量声明需显式类型标注；未知方法、非法签名、非法/重复产物名、安装未知产物、注册产物却未调用 `installArtifact`、缺失根源文件、脚本编译失败或非零退出均报错；未调用任何构建 API 时回退默认构建。

增量编译与 LTO：`.klang/out/<name>.cache` 保存输入指纹（源文件、依赖模块、产物名、优化级别、目标、LTO 开关与链接库），产物齐全且未变化时跳过重编译与重链接；`-Dlto`/`-Dlto=true|false` 启用 LTO（非 `pub` 非 `extern` 函数 `internal` 链接、`default<O2/O3>,globaldce` 删除未使用函数并生成 `.klang/out/<name>.bc` bitcode）。

调试信息：IR 输出包含 `!llvm.dbg.cu`、`!llvm.module.flags`（`Dwarf Version 4`、`Debug Info Version 3`）、`DICompileUnit`、按源文件生成的 `DIFile`、`DISubroutineType`、带实际文件/起始行号的 `DISubprogram`、按语句/表达式位置生成的 `DILocation`、`DIBasicType`、`DILocalVariable` 与 `llvm.dbg.declare` 局部变量声明；函数定义与指令附带 `!dbg` 位置；ELF 目标（如 `-Dtarget=x86_64-linux`）的 `.obj` 包含 `.debug_info` 等 DWARF 段。内部 klang 函数跨模块 ABI 支持库项目 `pub fn` 导出与消费项目 `extern klang fn` 声明调用（直接调用传 `ptr null` env，也可作函数值）。

C 互操作与 ABI：多文件模块的顶层声明在内部按文件身份改写为 `__f<file_id>$<name>`（`main` 保留原名，单文件模块与 `extern` 符号保留原名），跨文件 `pub` 调用由编译器改写；因此稳定 C ABI 导出请使用 `pub extern fn` 或单文件模块，不要依赖多文件模块未改写的 `pub fn` 符号名。`extern fn name(params) Ret` 声明 C ABI 外部函数（无隐藏 `env` 参数，支持基础类型与指针，支持末尾 `...` 可变参数并按 C 默认提升传递整数/浮点/指针实参，不可作函数值/方法/comptime/泛型）；`extern fn name(params) Ret { ... }` 导出 C ABI 函数供静态库跨模块链接消费；`asm("...")` 生成无操作数内联汇编；库产物 `.klang/out/<name>.lib`/`.a` 可通过其他项目 `build.klang` 的 `b.linkLib(path)` 与 `extern fn` 声明链接调用。

## 当前语言子集

```klang
interface Greeter {
    fn greet(self: *Self) i32
}

interface Ordered {
    fn gt(self: Self, other: Self) bool
}

fn (self: i32) gt(other: i32) bool {
    return self > other
}

fn max(comptime T: type where T: Ordered, a: T, b: T) T {
    return if (a.gt(b)) a else b
}

const Point = struct {
    x: i32,
    y: i32,
}

const ParseError = error{Empty, InvalidChar}

fn (self: *Point) shift(dx: i32) struct {} {
    self.x += dx
}

fn (self: *Point) greet() i32 {
    return self.x
}

fn parse(v: i32) Result(i32, ParseError) {
    if (v < 0) {
        return .{ .err = .Empty }
    }
    return .{ .ok = v }
}

fn main() Result(struct {}, ProcessError) {
    var p: Point = .{ .x = 1, .y = 2 }
    p.shift(3)
    const g: Greeter = Greeter.from(Point, &p)
    std.io.println(g.greet())
    const arr: [3]i32 = .{ 1, 2, 3 }
    var s: []i32 = arr[0..]
    s[0] = 10
    for s as item: i32, idx: usize {
        std.io.println(item)
    }
    const r: Result(i32, ParseError) = parse(p.x)
    const v: i32 = switch (r) {
        .ok as okv => okv,
        .err as e => switch (e) {
            .Empty => 0,
            .InvalidChar => 1,
        },
    }
    const small: Result(u8, CastError) = u8.from(v)
    const n: u8 = switch (small) {
        .ok as okv => okv,
        .err as e => 0,
    }
    std.io.println(n)
    std.io.println(max(i32, 3, 7))
    return .{ .ok = .{} }
}
```

- 变量作用域：内部作用域（块、`if`/`else`、`while`、`for` 循环体、`switch` 捕获分支、闭包体）禁止声明与任何外部作用域同名的变量，函数参数/`for` 绑定/`switch` 捕获/闭包参数同样计入，报 `redeclaration of '<name>' in inner scope is not allowed`；同一作用域重复声明报 `redefinition of '<name>'`；对已声明 `var` 的重新赋值（含在内部作用域赋值）合法。
- 未初始化占位：`undefined` 仅允许 `var name: Type = undefined`；读取前必须通过整体赋值、字段/索引赋值或取地址完成初始化，否则报 `use of uninitialized variable '<name>'`；`if`/`else` 与 `switch` 分支按继续路径合并，复合赋值先读后写；其他位置使用 `undefined` 报错。
- 类型：`struct {}`（空结构体，唯一值 `.{}`；无 `void` 特权类型）、`bool`、`i8..i128`、`u8..u128`、`usize`、`isize`、`f16/f32/f64/f128`、`[]const u8`、`[N]T`、`[]T`/`[]const T`、`*T`/`*const T`、函数类型 `fn(T1, T2) R`、元组类型 `(T1, T2)`、命名结构体、错误集 `error{...}` / `A | B`、`union(enum)`（当前 lowering 支持 `Result`/`Optional` 布局）、`Result(T, E)`、`Optional(T)`（两者由标准库 prelude `src/std/prelude.klang` 用 `type` 返回函数定义，编译器内建泛型 lowering）、`interface` 类型。
- 函数值：函数字面量 `fn(x: T) R { ... }` 与具名函数名可赋给变量、作为参数/返回值并通过变量或参数调用；函数字面量可按值捕获外层局部变量，支持嵌套闭包、逃逸返回与通过变量名自递归；泛型函数可用显式类型实参 `f(T)` 生成函数值；`Optional.unwrapOr`/`Optional.map`、`Result.map`/`Result.map_err`/`Result.or_else`/`Result.context` 组合子（`or_else` 接受 `fn(E) Result(T, F)`，`context` 以给定错误值替换错误）。
- 迭代器组合：`std.iter.zip(a, b)` 产出 `(A, B)` 元组（长度取较短者），`std.iter.enumerate(src)` 产出 `(usize, T)` 元组，`std.iter.filter(src, pred)` 按 `fn(T) bool` 过滤，`std.iter.map(src, f)` 映射为 `fn(T) U`（`U` 非 `struct {}`），`std.iter.take(src, n)` 取前 `n` 个元素，`std.iter.skip(src, n)` 跳过前 `n` 个元素；源支持数组、切片、字符串、整数范围 `a..b`、带 `iterate`/`next` 协议的自定义迭代器与组合子结果，结果存入 `var` 变量后通过 `while` 调用 `next()` 消费（`for` 仅接受内建迭代源），元组用 `.0`/`.1` 访问。
- 元组：类型 `(T1, T2)` 与字面量 `(e1, e2, ...)` / 位置复合字面量 `. { e1, e2, ... }`；在期望元组类型位置逐元素检查字段类型，支持赋值、传参、返回、嵌套与 `.0`/`.1` 访问。
- 线程与任务：`std.thread.spawn(worker, args)` 通过函数值启动 OS 线程并返回 `Result(Thread, ThreadError)`，`Thread.join()` 等待结束并返回 `Result(struct {}, ThreadError)`；`std.task.spawn` 接受返回 `Result(T, E)` 的 worker，`Task.join()` 返回 `Result(T, TaskError)`（`TaskError = error{SpawnFailed}`）并传播 worker 成功值；具名函数可直接作为函数值传入。
- 同步：`std.sync.Mutex` 支持 `std.sync.Mutex.init()`、`lock()`、`unlock()`、`tryLock()`（非阻塞返回 `bool`）、`deinit()`，可作为 `std.sync.Mutex`/`*std.sync.Mutex` 参数类型在多个线程间共享；`std.sync.Atomic(T)`（整数位宽 ≤128 或 f16/f32/f64，128 位经全局自旋锁）支持 `init`、`load`、`store`、`fetchAdd`、`fetchSub`、`swap`、`fetchAnd`、`fetchOr`、`fetchXor`、`cmpxchg`（返回 `(bool, T)`），可跨线程共享。
- 异步：`std.async.Future(T)` 泛型类型；`std.async.start(worker, args)` 在独立 OS 线程中启动计算并立即返回 Future，`std.async.map(fut, fn)` 映射成功值并传播失败，`std.async.andThen(fut, fn)` 串联 Future 并传播失败，`std.async.join(f1, f2)` 合并为 `Future((T1, T2))`，`std.async.race(f1, f2)` 返回首个成功 Future，`std.async.run(fut)` 等待完成并返回 `Result(T, AsyncError)`（`AsyncError = error{AsyncFailed}`）；`map`/`andThen`/`join`/`race` 各自启动后台线程解析输入并计算结果，不阻塞调用方。
- 读写锁：`std.sync.RwLock` 支持 `std.sync.RwLock.init()`、`lockRead()`、`unlockRead()`、`lockWrite()`、`unlockWrite()`、`deinit()`，多读者并发、单写者互斥。
- 条件变量：`std.sync.Condvar` 支持 `std.sync.Condvar.init()`、`wait(mutex)`、`signal()`、`broadcast()`、`deinit()`。
- 通道：`std.sync.Channel(T)` FIFO 通道，支持 `std.sync.Channel(T).init()`（无界）或 `init(capacity)`（有界，满时 `send` 阻塞）、`send(v)`、`trySend(v)`（非阻塞返回 `bool`）、`receive()`（阻塞等待，关闭且为空返回 `.none`）、`tryReceive()`（非阻塞返回 `Optional(T)`）、`close()`、`len()`、`isEmpty()`、`isClosed()`，可跨线程共享。
- 顶层声明：`const Name = struct { ... }`、`const Name = struct(comptime T: type) { ... }`、`const Name = error{...}`、`interface Name { fn method(self: *Self, ...) Ret ... }`、`interface Name(comptime T: type) { ... }`、函数、接收者方法 `fn (self: T) name(...) Ret` 与静态结构体方法 `fn Type.name(...) Ret`；同名方法可按接收者类型区分；结构体字段可加 `pub`，非 `pub` 字段仅定义文件内可访问，`pub` 字段随类型跨文件/跨包访问；静态方法以 `Type.name(args...)` 或跨包 `alias.file.Type.name(args...)` 调用。
- 接口：动态接口值必须通过 `Interface.from(T, &value)` 或 `Interface.from(T, value)` 显式构造并检查 `T` 方法集，`r.method(...)` 经 vtable 动态分发；静态 `where T: Interface` 约束按方法集结构化匹配，不要求 `implements` 或 `Interface.from` 而直接单态化；支持 `*Self`、`*const Self`、`Self` 接收者；接口方法签名可在其他参数/返回值使用 `Self` 并支持动态分发（thunk 在接口值与具体类型间解包/装箱，支持顶层 `Self`、`*Self` 参数与顶层 `Self`、`*Self` 返回值）；接口可声明关联类型 `type Item` 并在签名中使用 `Self.Item`，`where T: Interface` 静态约束按方法统一关联类型与实现类型并要求跨方法一致，含关联类型或嵌套 `Self` 的接口不支持动态构造与动态调用。
- 类型转换：整数与浮点支持 `T.from(x)`（返回 `Result(T, CastError)`，`CastError = error{Overflow}`，范围检查，浮点→整数截断取整）、`T.truncate(x)`（同类整数/浮点窄化）、`T.bitCast(x)`（同宽位重解释）、`T.wrap(x)`（整数）。
- 泛型：`fn f(comptime T: type where T: Interface, ...) Ret` 以 `f(i32, ...)` 显式类型实参调用；在调用点检查约束、按具体类型单态化并静态分发方法；泛型结构体 `struct(comptime T: type)` 与泛型接口 `interface Name(comptime T: type)` 以 `Box(i32)`/`Mapper(i32)` 显式类型实参实例化（支持多参数、嵌套、递归经指针/`Optional`、`where` 约束）；泛型结构体支持推断 `. { ... }` 与显式 `Box(i32){ ... }` 字面量、字段与方法、打印 `Box{ ... }`；泛型接口支持 `Mapper(i32).from(T, &value)` 动态分发与打印 `Mapper(i32)@0x<hex>`；`if` 只能作语句，表达式位置报 `if is a statement and cannot be used as an expression`。
- comptime：支持 `type` 作为 comptime 函数返回类型与 `union(enum)` 类型表达式（`Result`/`Optional` 由标准库 prelude 定义）；`comptime fn name(params) Ret { ... }` 编译期函数与 `comptime <expr>` 编译期表达式；解释器支持整型/布尔/浮点字面量、局部变量/赋值、`if`/`while`、`return`/`break`/`continue`、算术/比较/逻辑（短路）、`if` 语句与函数调用（可递归调用 comptime 函数与纯函数）；支持 `comptime n: i32`/`comptime flag: bool`/浮点及 `comptime T: type, comptime n: T` 值参数，在调用点求值并按值单态化内联为常量，值参数可用作数组长度 `[n]T`；提供整数范围、溢出与除零诊断。
- 语句无分号；`//` 行注释；字符串支持 `\n \r \t \\ \" \0`；语句按换行分隔。
- 支持 `const`/`var`、算术/比较/逻辑（短路）表达式、多函数与递归、`if/else if/else`、`while`、`for`（仅数组/切片/字符串/整数范围，支持 `break`/`continue`）、`return`、`defer`（块级逆序执行，覆盖 return/break/continue）、方法调用糖 `x.f(y)` → `f(x, y)`（自动取址/解引用接收者）、结构体字段读写、数组/切片索引与切片、`&`/`*` 指针、复合字面量 `.{ ... }` / `Name{ ... }`、`switch`（整数/区间/错误标签/`Result`/`Optional`/`enum`/`union(enum)`，穷尽检查与 payload 捕获）。
- 枚举与联合：顶层 `const Name = enum { ... }`、`union { ... }`、`union(enum) { ... }`；`enum` 支持默认 `u32`/显式底层整数类型、显式字段值、`Color.red`/`.red`、`==`/`!=`、`toInt()`、`EnumName.fromInt(x)` 与穷尽 `switch`、打印 `EnumName.field`；无标签 `union` 字段共享偏移 0 存储且一次初始化一个字段；`union(enum)` 布局 `{ tag, payload }`，字段读取校验标签（失败输出 `error: invalid union field access` 并退出 1），载荷变体 `switch` 可用 `as v`/`as _` 捕获，字段赋值切换标签。
- 迭代：`for` 仅支持内建迭代源（数组/切片/字符串/整数范围）；用户自定义类型、接口值与 `std.iter` 迭代器用于 `for` 报 `type '<T>' is not a builtin iterable`；自定义迭代与 `std.iter` 结果用 `while` 显式调用 `next()` 消费；组合子返回 `std.iter.iterator` 类型。
- 浮点：支持 `f16/f32/f64/f128` 类型、十进制小数/指数下划线字面量（默认 `f64`）、`-`、`+ - * / %`、比较与 `if` 条件；不支持整数与浮点隐式混合运算；`std.io.println` 支持 `f16/f32/f64`（6 位小数）。
- `std.io.println` 支持字符串、布尔、全部整数（含 `i128`/`u128`）、`f16/f32/f64/f128` 与错误集标签名；`f128` 经位级转换输出 20 位小数；同时支持递归打印结构体（`Name{ .f = v }`）、元组（`(a, b)`）、`Optional(T)`（`some(v)`/`none`）、`Result(T, E)`（`ok(v)`/`err(e)`）、指针、接口、函数值、`Allocator` 与非 u8 数组/切片，嵌套字符串带引号转义。
- 测试：`test` 是关键字，顶层 `test "<名称>" { ... }` 或 `test "<名称>" (t: *std.testing.T) { ... }`（无宏/属性）；无参测试返回 `struct {}` 或 `Result(struct {}, TestError)`，带 `t` 测试返回 `struct {}` 并由运行器检查 `t.failed`；`std.testing` 提供 `expectEq`/`expectNe`/`expectTrue`/`expectFalse`/`expectOk`/`expectErr`/`expectSome`/`expectNone`/`all`/`unwrapOk`（返回 `Result(struct {}, TestError)`，不 panic）与收集器 `std.testing.T`/`TestFailure`；`expectEq`/`expectNe` 支持结构化等价比较；`klang build` 忽略测试块与测试文件；源码内嵌测试可访问同文件 `pub` 与非 `pub` 声明，跨文件仅 `pub` 声明；测试内 panic 不捕获、直接终止进程。
- 模块：项目根目录（含子目录）所有非测试 `.klang` 文件属于同一模块；目录只是文件路径，不再单独构成子包；同模块内也需显式 `from self import <文件> as <别名>`；`pub` 顶层声明仅对显式 import 了该文件的代码可见，经 `文件别名.<声明>` 访问；非 `pub` 仅定义文件内可见；不同文件允许同名 `pub` 声明，同一文件内重名报错；模块别名不能直接访问成员（报 `module alias '<alias>' cannot access members directly`）；多文件模块内部符号改写为 `__f<file_id>$<name>`，`main` 保留原名，单文件模块保持原名。
- import：唯一语法 `from <模块> import <文件> as <文件别名>`，每行一条、不支持分组，旧 `import "path"` 与 `import (...)` 报错；`<模块>` 为 `self`、`klang.mod` 的 `require ... as` 模块别名或完整模块逻辑名（取默认版本），模块别名只在定义它的项目生效、依赖方看不到；`<文件>` 相对模块根/缓存版本根且不含 `.klang` 扩展名，允许关键字段段（含独立 `as`/`import` 段）和数字开头段，路径 token 不得含空白且各段不得为空/`.`/`..`；文件别名不能重复、不能与同模块 `pub` 声明（含 `pub extern fn`）同名、不能是关键字、`self` 或上下文关键字 `from`；同模块文件循环报 `circular import dependency`，跨模块循环报 `circular module dependency`（同逻辑名多版本共存时路径标签带 `@<version>`）；不同版本类型不互通；旧 `src/` 缓存布局会在文件解析时报迁移提示。
- 依赖：`klang.mod` 只有 `module`、`version`、`require (...)`（支持 `as <模块别名>`、`git <url> [ref <ref>]`），无 `alias` 块；同一模块首次 require 为默认版本不写 `as`，后续必须写 `as`；模块别名项目内唯一、不得等于逻辑名最后一段、非关键字（含 `from`/`test`）、非 `self`；`require` 校验诊断使用条目所在行号；依赖从 `$KLANG_PATH/pkg/mod/<module>/<version>/`（未设置回退 `~/.klang`）版本根目录加载，支持直接与传递依赖、完整模块路径/别名导入与多版本隔离；`klang.lock` 记录模块逻辑名、版本与 `h1:<sha256>` 哈希（不记录模块别名），构建/运行/测试时自动生成或校验，锁哈希失配会提示运行 `klang get` 刷新锁文件与缓存（旧 `src/` 布局需重新获取）。
- 依赖网络能力：设置 `KLANG_REGISTRY=<base_url>` 与 `KLANG_REGISTRY_PUBKEY=<ed25519 公钥 hex>` 后，缺失依赖从 `<base_url>/mod/<module>/@v/<version>.klpkg`（`KLANGPKG1` 包）与 `.sig`（Ed25519 十六进制签名）下载，校验签名与 `klang.mod` 后写入缓存；`require` 支持 `^`、`~`、比较符、`1.x`、`*` 等语义化版本范围，由 `klang get`/`mod tidy`/`get <module>@<range>` 查询 `<base_url>/mod/<module>/versions` 并解析为最高匹配精确版本；`git <url> [ref <ref>]` 通过 `git clone`/`git checkout` 拉取；多个缺失直接依赖并发下载。
- `klang.mod` 支持 `module <path>` 与 `version <v>`。
- `klang fmt` 规则：4 空格缩进、`{` 不换行、运算符/逗号/冒号空格规范、去分号、保留源码换行、末尾单换行；from-import 规范为单行 `from <模块> import <文件> as <别名>`，看似 from-import 但不完整/非法的行返回 `invalid from-import declaration; expected 'from <module> import <file> as <alias>'` 诊断而不是按普通 token 排版。

## 架构

- 前端：`src/lexer.zig` → `src/parser.zig`（AST 见 `src/ast.zig`，支持 `union(enum)`、`type` 函数返回与 `from <模块> import <文件> as <别名>` 上下文关键字解析）→ `src/packages.zig`（模块与文件级 import 解析、别名冲突/私有访问/文件与模块循环检测、按文件符号改写）→ `src/sema.zig`（内嵌 `src/std/prelude.klang` 提供 `Result`/`Optional` 标准库定义并 lowering 为内建泛型；结构体/错误集/接口类型（错误集保持独立语言规则与 i32 布局、`Result`/`Optional` 保持 prelude 定义与 i8 标签专用布局，三者内部经 `TaggedView` 与 `union(enum)` 共享变体视图、switch 标签检查与标签比较）、跨文件 `pub` 可见性、穷尽性检查、泛型约束与单态化、`undefined` 路径敏感初始化检查）。
- 后端：`src/codegen.zig` 生成 LLVM IR 文本（结构体命名类型、切片 `{ptr, i64}`、`Result`/`Optional` 标签结构、接口值/vtable/thunk、泛型特化函数、`switch` 表达式与 `for`/`if` 语句控制流、内建 `for` 索引循环、整数转换、协程后端）；`src/llvm_c.zig` 经 LLVM-C API 解析、验证、运行 `mem2reg,instcombine<no-verify-fixpoint>,simplifycfg` 并输出目标文件（riscv64 目标机配置 `generic-rv64` 与 `+m,+a,+f,+d,+c` 匹配 zig cc lp64d ABI；arm 目标机配置 `generic` 与 `+vfp3,+d16,+thumb2,+neon`，`arm-linux-musl` 映射为 `arm-linux-musleabihf`；`calloc` 参数与声明按指针位宽生成 `i32`/`i64`）；`src/driver.zig` 递归收集同模块文件并加载版本根布局的外部依赖后合并解析并调用 `zig cc` 链接。
- 工具链：`src/main.zig`（CLI、`KLANG_PATH`）、`src/driver.zig`（build/run/test/get/fmt/doc/list/mod tidy、依赖加载与锁文件校验、按文件诊断）、`src/mod.zig`（klang.mod 解析与校验，require 记录行号）、`src/lock.zig`（klang.lock 与哈希）、`src/fmt.zig`（格式化与 diff，from-import 诊断）。
- 测试：各模块内单元测试 + `tests/e2e.zig`（黑盒调用已安装的 `klang` 可执行文件）。

## 已知限制

- 尚未支持对运行时赋值后的变量进行 comptime 求值；用户态协程提供 Windows Fiber、POSIX ucontext（`x86_64-linux-gnu`）与 `x86_64-linux-musl`/`aarch64-linux-musl`/`riscv64-linux-musl`/`x86-linux-musl`/`arm-linux-musl`/`x86_64-macos`/`aarch64-macos` 汇编上下文切换后端，LLVM/驱动未支持架构的协程后端未提供（`aarch64-linux-musl`/`riscv64-linux-musl`/`x86-linux-musl`/`arm-linux-musl`/`x86_64-macos`/`aarch64-macos` 仅交叉构建与 IR 断言验证）。
- `for` 仅支持内建迭代源（数组/切片/字符串/整数范围），自定义迭代器协议与接口/`std.iter` 迭代器用于 `for` 均已移除；`std.iter.zip`/`enumerate`/`filter` 组合子源仍支持数组、切片、字符串、范围、自定义迭代器与组合子串联，结果需存 `var` 后经 `while` + `next()` 消费；元组声明、赋值与函数参数位置均支持解构（嵌套、`_` 忽略、声明可选类型注解）；支持嵌套元组链式数字字段访问（如 `nested.0.1`）；`std.thread` 支持 `spawn`/`join`/`detach`，`std.task` 仅支持 `spawn`/`join` 且使用固定 4 工作线程池与每任务条件变量实现，未提供用户态栈切换协程；`std.thread`/`std.task`/`std.async`/`std.sync` 支持 `x86_64-linux`/`aarch64-linux`/`x86-linux`/`x86_64-windows` 等目标构建并在 Linux 目标运行；`wasm32`/`freestanding` 目标使用线程/任务/异步/同步/通道原语在构建期报错。`std.iter` 支持 `map`/`filter`/`zip`/`enumerate`/`take`/`skip`、归约组合子 `fold`/`any`/`all`/`count` 与查找组合子 `find`/`position`/`last`/`nth`；`std.string` 支持 `eql`/`startsWith`/`endsWith`/`indexOf`/`contains`/`trim`；`std.time` 支持 `timestamp`/`sleep`/`nanoTimestamp`/`millis`；`Task` 支持 `isDone`。显式分配器支持 `std.mem.Allocator`/`std.heap.page_allocator` 的 `alloc`/`dupe`/`realloc`/`free` 与 `std.mem.Allocator.init` 自定义回调，内置 `std.ArrayList(T)`/`std.ArrayListUnmanaged(T)` 支持 `init`/`append`/`appendSlice`/`insert`/`pop`/`get`/`set`/`first`/`last`/`indexOf`/`contains`/`reverse`/`orderedRemove`/`swapRemove`/`ensureTotalCapacity`/`ensureUnusedCapacity`/`resize`/`shrinkRetainingCapacity`/`clearRetainingCapacity`/`deinit`/`toOwnedSlice`/`.items`。
- 泛型函数调用与泛型结构体复合字面量支持省略类型实参并按实参/字段推断，泛型结构体/接口类型标注仍显式写出类型实参；`Interface.from` 第二参数支持指向具体值的指针或具体值本身；关联类型接口动态构造按具体类型绑定 `Self.Item`，未绑定关联类型的接口值动态调用关联类型方法报错；`T.from` 等转换覆盖整数与浮点。
- 闭包按引用捕获外层局部变量（被捕获变量分配在堆单元上共享），支持逃逸闭包共享状态、捕获变量赋值写回外层变量，捕获常量赋值报错 `cannot assign to captured constant`；匿名函数递归通过变量自身名捕获闭包值实现；泛型函数值需显式写出类型实参 `f(T)` 且要求函数有运行时参数；`Allocator.init` 支持捕获型闭包回调（内部经 `%klang.alloc_ctx` 状态与适配函数传递各回调 env，分配器值保持 4 指针布局）。
- 指针、接口、函数值、`Allocator` 与非 u8 数组/切片已支持打印；`f128` 在极大/极小/特殊值下回退 `double` `%.20f`。
- 链接阶段依赖 `zig cc` 提供的 C 运行时；LLVM 后端已初始化 X86/AArch64/ARM/RISCV/WebAssembly 目标，`x86_64-linux`/`aarch64-linux`/`x86-linux` 等 Linux 目标与 Windows 目标可跨目标构建，Linux 目标产物可运行，`wasm32`/`freestanding` 目标不支持线程/任务/异步/同步/通道运行（构建期报错限制）。
- Windows 目标在 `main` 入口调用 `_setmode(1, 32768)`/`_setmode(2, 32768)` 将 stdout/stderr 切换为二进制模式，所有目标输出行尾统一为 `\n`。
