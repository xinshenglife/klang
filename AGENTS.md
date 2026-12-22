# AGENTS.md

本文件给 AI 协作者读；人读说明见 README.md。执行依据以本文件为准。

## 目标

按 `docs/spec-v1.1.md` 实现 klang 语言编译器与工具链。当前处于里程碑 64：Zig 0.17.1 实现，进程内 LLVM-C API 完成 IR 解析/验证/优化/目标文件生成，`zig cc` 负责链接；在里程碑 63 基础上支持 `Interface.from` 非指针第二参数与 `Self` 非接收者位置动态分发。

## 边界（里程碑 64 已实现）

- 类型：`void`、`bool`、`i8/i16/i32/i64/i128`、`u8/u16/u32/u64/u128`、`usize`(=u64)、`isize`(=i64)、`f16/f32/f64/f128`、`[]const u8`（字符串/字节切片）、`[N]T`、`[]T`/`[]const T`、`*T`/`*const T`、函数类型 `fn(T1, T2) R`、元组类型 `(T1, T2)`、命名结构体、错误集 `error{...}` 与并集 `A | B`、`Result(T, E)`、`Optional(T)`、`interface` 类型。
- 顶层声明：`const Name = struct { field: Type, ... }`、`const Name = struct(comptime T: type) { ... }`、`const Name = error{Tag, ...}`、`interface Name { fn method(self: *Self, ...) Ret ... }`、`interface Name(comptime T: type) { ... }`、函数；接收者方法语法 `fn (self: T) name(...) Ret { ... }` 等价于首参 `self: T` 的普通函数；同名方法可按接收者类型区分。
- 接口：`Interface.from(T, &value)` 与 `Interface.from(T, value)` 在构造点检查 `T` 的方法集并生成 vtable，接口值布局 `{ptr, ptr}`（指针参数共享原值，值参数堆拷贝具体值并持有）；`r.method(...)` 通过 vtable 动态分发；支持 `self: *Self`、`self: *const Self`、`self: Self` 接收者；接口方法签名允许在其他参数/返回值使用 `Self` 并支持动态分发（thunk 在接口值与具体类型之间解包/装箱，支持顶层 `Self`、`*Self`/`*const Self` 参数与顶层 `Self`、`*Self` 返回值；接口指针参数按只读接口值传递）；接口体内可声明关联类型 `type Item`，方法签名可用 `Self.Item`，`where T: Interface` 静态约束按方法逐一统一 `Self.Item` 与实现方法的具体类型并要求跨方法一致；含关联类型或嵌套 `Self`（如切片/`Optional`/`Result` 内）的接口动态构造与动态调用报错。
- 类型转换：整数与浮点类型支持 `T.from(x)`（返回 `Result(T, CastError)`，`CastError = error{Overflow}`；整数↔整数、整数→浮点、浮点→整数、浮点↔浮点均做范围检查，浮点→整数按截断取整，浮点窄化允许 NaN）、`T.truncate(x)`（同类整数或同类浮点窄化）、`T.bitCast(x)`（同宽整数/浮点位重解释）、`T.wrap(x)`（整数）；`truncate`/`wrap` 目标不得宽于源类型。
- 泛型：支持 `fn f(comptime T: type where T: Interface, ...) Ret` 显式类型实参调用 `f(i32, ...)`；在调用点检查 `where` 约束、按具体类型单态化函数体并静态分发方法；泛型结构体 `const Box = struct(comptime T: type) { value: T }` 与泛型接口 `interface Mapper(comptime T: type) { fn map(self: *Self, x: T) T }` 以 `Box(i32)` / `Mapper(i32)` 显式类型实参实例化（支持多类型参数、嵌套实例化、递归经指针/`Optional` 间接、`where` 约束检查）；泛型结构体支持推断复合字面量 `.{ ... }` 与显式 `Box(i32){ ... }`、字段读写/嵌套、接收者方法、递归打印显示 `Box{ ... }`；泛型接口支持 `Mapper(i32).from(T, &value)` 动态分发与打印显示 `Mapper(i32)@0x<hex>`；`if (cond) a else b` 可作表达式（分支类型必须一致）。
- comptime：支持 `comptime fn name(params) Ret { ... }` 编译期函数（可 `pub`，仅能在 comptime 上下文调用，运行期调用报错）与 `comptime <expr>` 表达式；编译期解释器在语义分析阶段求值整型/布尔/浮点字面量、局部变量与赋值、`if`/`while`、`return`/`break`/`continue`、算术/比较/逻辑（短路）表达式、`if` 表达式与函数调用（可递归调用 comptime 函数与纯函数）；支持 `fn f(comptime n: i32, ...)` / `comptime flag: bool` / 浮点及 `comptime T: type, comptime n: T` 值参数（在调用点求值实参、按值单态化并内联为常量，值参数可用作数组长度 `[n]T`）；comptime 整数范围检查与除零/溢出诊断。
- 模块：项目根目录全部非测试 `.klang` 文件合并为同一模块；顶层 `pub fn` / `pub const`（struct/error）/ `pub interface` 在模块内自动可见，非 `pub` 声明仅定义文件内可见；跨文件访问私有函数/类型/方法报错；同模块顶层声明共享命名空间且重名报错；`klang test` 测试文件链接同模块非 `main` 库文件中的 `pub` 声明。
- 子包：项目根目录下的子目录（排除 `test/`、构建目录与 `*_test.klang`）各自为独立子包；支持 `import <module_path>/<rel_dir>` 与分组 `import (...)`；导入别名为相对目录最后一段，用 `别名.<文件stem>.<声明>` 或 `别名.<声明>` 访问子包 `pub` 声明（函数、类型、接口、错误集、泛型、复合字面量、接口 `from`、静态结构体方法）；子包内同包 `pub` 跨文件可见、非 `pub` 仅文件内可见；子包间支持相互导入；子包可 `import <自身模块路径>` 导入根包（别名取模块路径最后一段）访问根包 `pub` 声明，根包与子包之间的相互引用不作为循环依赖报错；未知包、重复别名、根包导入根包、子包间循环依赖与跨包私有访问报错。
- 依赖：`klang.mod` 支持 `module`、`version`、`require (...)`/`require <module> <version> [as <alias>]`、`alias (...)`/`alias <name> = <module> <version>`，校验同一模块第二次 require 必须用别名、别名不得与模块路径最后一段冲突、别名指向已 require 的模块版本；`build`/`run`/`test` 从 `$KLANG_PATH/pkg/mod/<module>/<version>/`（未设置回退 `~/.klang`）加载直接与传递依赖（源码根为缓存版本目录下 `src/`（存在时）或版本目录），支持按完整模块路径、默认版本、require `as` 别名与 `alias` 声明导入外部包、多版本隔离；自动生成/校验 `klang.lock`（模块版本与每个依赖 `h1:<sha256>` 哈希，不匹配报错）；`klang get` 无参数校验本地缓存并重写锁文件，`klang get <module>@<version> [as <alias>]` 校验本地缓存、写入 `klang.mod` 依赖并刷新 `klang.lock`（不联网下载）。
- 声明：`var name: Type = expr`、`const name: Type = expr`；省略类型时由初始化表达式推断（整数字面量推断为 `i64`）；`undefined` 仅可用于有明确期望类型的初始化/赋值位置（无期望类型或 `void` 报错），代码生成 `undef`。
- 表达式：整数字面量（十进制、`0x`、`0b`、下划线）、浮点字面量（十进制小数/指数、下划线，默认 `f64`）、布尔、字符串、标识符、`void`、`.Tag` 错误标签、一元 `-` `!` `&` `*`、算术 `+ - * / %`、比较 `== != < <= > >=`、逻辑 `&& ||`（短路）、括号、函数调用、方法调用糖 `x.f(...)` → `f(x, ...)`（首参为 `*T` 且接收者为可变左值时自动取址，首参为值且接收者为指针时自动解引用）、字段访问 `x.f` 与 `.len`、索引 `a[i]`、切片 `a[start..end]`/`a[start..]`、复合字面量 `.{ ... }` / `Name{ ... }`、`switch` 表达式。
- 语句：声明、左值赋值与复合赋值 `= += -= *= /= %=`（目标可为标识符、字段、索引、解引用）、`if/else if/else`、`while`、`for`、`break`/`continue`、`return`、`defer`（块级作用域，逆序执行，覆盖 return/break/continue 路径）、嵌套块、表达式语句（函数调用、方法调用、`switch`）。
- 结构体：值语义传参/返回/赋值；字段读写与嵌套；结构体字面量字段顺序任意但须完整且不重复；递归结构体必须经指针/切片间接；字段支持 `pub` 修饰（`pub field: Type`），非 `pub` 字段仅定义文件内可读/写/字面量初始化，跨文件或跨包访问报错，`pub` 字段随类型可见性跨文件/跨包访问；支持静态结构体方法声明 `fn Type.name(params) Ret { ... }`（可 `pub`，类型可为当前文件/子包/导入包的类型），以 `Type.name(args...)` 或跨包 `alias.file.Type.name(args...)` 调用，跨包调用检查方法 `pub` 可见性，未知静态方法报错，静态方法不可为 comptime 或带 comptime 参数。
- 数组/切片：数组 `[N]T` 编译期长度，`.{...}` 初始化；切片为 `{ptr, i64}` 视图；`[N]T` 可在函数实参、变量初始化、赋值、返回、结构体字段初始化与 `std.io.println` 中隐式退化为 `[]T`/`[]const T`（u8 数组退化为 `str`）；数组/切片/字符串可索引（数组/可变切片可写）、可切片、可 `.len`、可 `for` 迭代；可变 `[N]u8`/`[]u8` 切片得到 `[]u8`，不可变 u8 数组/切片/字符串切片得到 `[]const u8`（str）；`[]u8` 可读视图可作字符串与 `std.io.println`；索引与切片在运行时检查越界/逆序（`icmp uge`/`ugt`），失败调用 `@klang.bounds_fail` 输出 `error: index out of bounds` 并以退出码 1 结束。
- 指针：`&lvalue` 生成 `*T`（不可变左值为 `*const T`），`*p` 解引用读写；指针到结构体字段访问自动解引用；指针到数组/切片/字符串支持索引/切片/`.len`/`for`；`*const` 禁止写。
- `switch`：整数分支（字面量、`a...b` 闭区间、必须有 `else`）、错误集/`Result`/`Optional` 标签分支（必须穷尽或 `else`）、`=> |name|` 捕获 payload、分支体可为表达式/块/`return`；重复/重叠分支、缺失穷尽分支报错；可作表达式与语句。
- 错误集/`Result`/`Optional`：错误集声明与 `A | B` 并集（标签全局唯一 id）；`Result(T, E)` 用 `.{ .ok = v }` / `.{ .err = e }`（`T=void` 用 `.{ .ok = void }`）；`Optional(T)` 用 `.{ .some = v }` / `.{ .none }`；`switch` 穷尽解包；窄错误集可赋给宽错误集；组合子 `Optional.unwrapOr(opt, default)`、`Optional.map(opt, f)`、`Result.map(r, f)`、`Result.map_err(r, f)`、`Result.or_else(r, f)`（`f: fn(E) Result(T, F)`，成功时转换错误类型、失败时调用 `f(err)`，要求 ok 类型非 `void`）、`Result.context(r, ctx)`（`ctx` 可为错误集值、字符串 `str` 或带 payload 错误结构，失败时以 `ctx` 替换错误，返回 `Result(T, CtxType)`）；错误可带 payload：`const E = struct { tag: error{...}, ... }` 可作为 `Result` 错误类型，支持字面量构造、`switch` 解包与访问 `e.tag`/payload 字段、`Result.map_err`/`or_else`/`context`，递归打印输出 `Name{ .tag = Tag, ... }`（函数值 `f` 为非捕获函数字面量或函数值，`Optional.map` 函数不能返回 `void`，`Result.map` 要求 ok 类型非 `void`，`Result.map_err` 函数不能返回 `void`）。
- 函数类型与函数值：类型语法 `fn(T1, T2) R`；函数值布局 `%klang.fn = { ptr code, ptr env }`，所有非 `main` 函数带隐藏首参 `ptr %env`（直接调用传 `null`）；非捕获/捕获函数字面量 `fn(x: T) R { ... }` 与具名非方法函数名均可作为函数值，可赋给变量、作为参数/返回值、通过变量或参数调用；函数字面量按值捕获外层局部变量（首次引用顺序存入堆上 env 结构，捕获副本在闭包内不可赋值），支持嵌套闭包与逃逸返回；`const f = fn(...) { ... f(...) ... }` 支持匿名函数自递归（env 保存闭包自身）；泛型函数值通过显式类型实参表达式 `f(T)` 生成（要求函数有运行时参数）；泛型函数体内函数字面量随单态化克隆；闭包函数值可经 `Optional.map`/`Result.map`/`std.iter.filter`/线程与任务 worker 等路径调用。
- 元组与 `std.iter`：元组类型 `(T1, T2, ...)` 与元组字面量 `(e1, e2, ...)` / 位置复合字面量 `. { e1, e2, ... }`（期望元组类型上下文逐元素按字段类型检查，元素不得为 `void`），用 `.0`/`.1` 等数字字段访问（支持链式 `t.0.1` 嵌套访问，词法/解析层拆分 `.0.1` 浮点词素）；支持声明语句元组解构 `const (a, b) = expr` / `var (a, b) = expr`（可嵌套 `((a, b), c)`、可用 `_` 忽略、可带 `: (T1, T2)` 类型注解，解析器脱糖为临时变量与逐字段绑定）；`std.iter.zip(a, b)` 返回 `(A, B)` 元组迭代器（长度取两者较短者），`std.iter.enumerate(src)` 返回 `(usize, T)` 元组迭代器，`std.iter.filter(src, pred)` 返回满足 `fn(T) bool` 谓词的元素迭代器；源支持数组（自动退化为切片）、切片、字符串、整数范围 `a..b`、带 `iterate`/`next` 协议的自定义可迭代类型（或直接带 `next` 的迭代器类型）以及 `std.iter` 组合子结果，结果可直接用于 `for` 或存入变量后迭代，迭代器内部惰性保存源状态实现流式缓冲。
- 线程 `std.thread`：内置 `ThreadError = error{SpawnFailed}`；`std.thread.spawn(worker, args)` 要求 `worker` 为函数值且返回 `Result(void, E)`、`args` 为与 `worker` 参数逐项匹配的元组（常写作 `. { ... }`），返回 `Result(Thread, ThreadError)`；`Thread.join()` 等待线程结束并返回 `Result(void, ThreadError)`；通过 `pthread_create`/`pthread_join` 启动与回收 OS 线程，worker 返回值不向 `join` 传播。
- 任务 `std.task`：内置 `TaskError = error{SpawnFailed}`；`std.task.spawn(worker, args)` 要求 `worker` 返回任意 `Result(T, E)`、`args` 为逐项匹配元组，返回 `Result(Task, TaskError)`；`Task.join()` 等待任务完成并返回 `Result(T, TaskError)`，成功时传播 worker 的 ok 载荷，worker 失败或调度失败时返回 `.SpawnFailed`；运行时维护固定 4 个 OS 工作线程与 1024 槽环形任务队列（惰性初始化），任务在池线程栈上按提交顺序执行，`join` 通过每任务互斥锁/条件变量等待完成；未提供用户态栈切换协程。
- 互斥锁 `std.sync.Mutex`：类型名可用于 `std.sync.Mutex`/`*std.sync.Mutex` 标注；`std.sync.Mutex.init()` 在堆上初始化 `pthread_mutex_t` 并返回 Mutex 值；实例方法 `lock()`、`unlock()`、`tryLock()`（非阻塞加锁，成功返回 `true`，已被占用返回 `false`）、`deinit()`（`deinit` 销毁并释放内部内存）；方法接收者支持值与指针。
- 读写锁 `std.sync.RwLock`：类型名可用于 `std.sync.RwLock`/`*std.sync.RwLock` 标注；`std.sync.RwLock.init()` 初始化堆上互斥锁与条件变量并返回 RwLock 值；实例方法 `lockRead()`、`unlockRead()`、`lockWrite()`、`unlockWrite()`、`deinit()`；多读者并发、单写者互斥（写者优先，避免写者饥饿）；方法接收者支持值与指针。
- 条件变量 `std.sync.Condvar`：类型名可用于 `std.sync.Condvar`/`*std.sync.Condvar` 标注；`std.sync.Condvar.init()` 初始化堆上 `pthread_cond_t` 并返回 Condvar 值；实例方法 `wait(mutex)`（接受 `std.sync.Mutex` 或 `*std.sync.Mutex`，底层 `pthread_cond_wait`）、`signal()`、`broadcast()`、`deinit()`；方法接收者支持值与指针。
- 原子 `std.sync.Atomic(T)`：`T` 为位宽 ≤128 的整数类型或浮点类型 `f16`/`f32`/`f64`（浮点原子操作经同宽整数位级转换；`fetchAnd`/`fetchOr`/`fetchXor` 仅支持整数；128 位整数原子操作通过全局自旋锁串行化）；`std.sync.Atomic(T).init(v)` 返回值类型原子变量，实例方法 `load()`、`store(v)`、`fetchAdd(v)`、`fetchSub(v)`、`swap(v)`、`fetchAnd(v)`、`fetchOr(v)`、`fetchXor(v)`、`cmpxchg(expected, desired)`（`load`/`fetchAdd`/`fetchSub`/`swap`/`fetchAnd`/`fetchOr`/`fetchXor` 返回操作前旧值，`store` 返回 `void`，`cmpxchg` 返回 `(bool, T)` 成功标志与操作前旧值）；支持值与指针接收者（值接收者须为可赋值左值），代码生成使用 LLVM 原子 `load`/`store`/`atomicrmw`/`cmpxchg`（`seq_cst`）。
- 异步 `std.async`：内置 `AsyncError = error{AsyncFailed}`；`std.async.Future(T)` 为泛型类型（`T` 不得为 `void`）；`std.async.start(worker, args)` 要求 `worker` 为函数值且返回 `Result(T, E)`、`args` 为逐项匹配的元组，返回 `Future(T)`；`std.async.map(fut, f)` 要求 `f: fn(T) U` 且 `U` 非 `void`，失败状态向结果 Future 传播；`std.async.andThen(fut, f)` 要求 `f: fn(T) Future(U)`，失败时传播失败且不调用 `f`；`std.async.join(f1, f2)` 返回 `Future((T1, T2))`（任一失败则失败）；`std.async.race(f1, f2)` 要求两 Future 元素类型相同，返回首个成功 Future（均失败则失败）；`std.async.run(fut)` 返回 `Result(T, AsyncError)`；`start` 分配状态与互斥锁/条件变量并在独立 OS 线程执行 worker，立即返回 Future；`run` 及 `map`/`andThen`/`join`/`race` 通过 `@klang.async.resolve` 等待完成并 join 线程；`map`/`andThen`/`join`/`race` 各自分配状态并启动后台线程，在后台线程内解析输入 Future、计算并写入结果 cell，立即返回新 Future；线程创建失败时 `run` 返回 `.AsyncFailed`。
- 通道 `std.sync.Channel(T)`：`T` 不得为 `void`；`std.sync.Channel(T).init()` 创建无界 FIFO 通道，`init(capacity)` 创建容量为 `capacity` 的有界通道（堆上互斥锁、接收/发送条件变量与链表队列）；实例方法 `send(v)`（加锁追加节点并唤醒接收者；有界且队列满时阻塞等待，关闭后丢弃并返回）、`trySend(v)`（非阻塞：已关闭或队列已满返回 `false`，否则入队返回 `true`）、`receive()`（为空时阻塞等待，关闭且为空返回 `Optional(T)` 的 `.none`，否则 `.some` 返回队首元素并唤醒等待发送者）、`tryReceive()`（非阻塞：为空立即返回 `.none`，否则弹出队首返回 `.some`）、`close()`（标记关闭并广播唤醒接收与发送等待者）、`len()`（返回当前元素个数 `usize`）、`isEmpty()`/`isClosed()`（返回 `bool`）；支持值与指针接收者（值接收者须为可赋值左值）；类型名可用于 `std.sync.Channel(T)`/`*std.sync.Channel(T)` 标注。
- `for`：数组、切片、字符串、整数范围 `a..b`、自定义迭代器；绑定 `for iterable as item: T`，可带 `, idx: usize`；类型可写 `_` 推断；`break`/`continue` 支持嵌套循环与 `defer` 清理。
- 自定义迭代器协议：非内建可迭代类型须有 `iterate(self) I` 方法，`I` 须有 `next(self) Optional(T)` 方法；`for` 展开为一次 `iterate()` 与循环 `next()`，`.some` 绑定元素、`.none` 结束，索引从 0 递增；`iterate`/`next` 的接收者支持值/指针/`*const` 与接口动态分发。
- 语句**无分号**（§20 优先，全篇带分号的示例视为待修正）；解析器遇 `;` 报错，`klang fmt` 删除分号；语句按换行分隔，表达式内二元/后缀运算符须与左侧同行（括号/方括号/复合字面量内除外）。
- 函数：多函数、参数与返回值、递归、前向引用；`main` 必须为 `fn main() void` 且无参数；非 void 函数必须保证有返回路径。
- 标准库入口：`std.io.print(x)` 与 `std.io.println(x)` 支持相同类型集合，前者不追加换行、后者追加换行；`std.io.println(x)` 支持字符串、布尔、全部整数（含 `i128`/`u128`）、`f16/f32/f64/f128` 与错误集（打印标签名）（字符串经 `printf("%.*s\n")`，布尔经 `puts`，≤64 位整数经 `printf` 格式化，`i128`/`u128` 经 IR 辅助函数 `@klang.print.i128`/`@klang.print.u128` 逐位 `putchar` 输出，`f16/f32` 经 `fpext` 转 `double` 后 `printf("%.6f\n")`，`f128` 经 `@klang.print.f128` 按 IEEE binary128 位级转换为整数并输出 20 位小数（极大/极小/特殊值回退 `double` `%.20f`），错误集经 `icmp`/`select` 选择标签字符串后 `puts`）；支持递归打印命名结构体（`Name{ .f = v, ... }`，空结构体 `Name{}`）、元组（`(a, b)`）、`Optional(T)`（`some(v)`/`none`）与 `Result(T, E)`（`ok(v)`/`err(e)`），嵌套原始值复用无换行格式，嵌套字符串以双引号包裹并转义换行/制表/回车/引号/反斜杠，`void` 载荷打印 `void`，指针打印 `0x<hex>`、函数值打印 `fn@0x<hex>`、接口打印 `Name@0x<hex>`、`Allocator` 打印 `Allocator`、非 u8 数组/切片打印 `[a, b, ...]`。
- 显式分配器：内置类型 `std.mem.Allocator`（LLVM `%klang.allocator = type { ptr, ptr, ptr, ptr }`，字段依次为 `ctx`、`alloc_fn`、`free_fn`、`realloc_fn`）与 `std.heap.page_allocator`（零值，回调为空时回退 `malloc`/`free`/`realloc`）；`std.mem.Allocator.init(ctx: *u8, alloc: fn(*u8, usize) Optional(*u8), free: fn(*u8, *u8) void, realloc: fn(*u8, *u8, usize) Optional(*u8))` 构造自定义分配器；内置错误集 `AllocError = error{OutOfMemory}`；支持 `allocator.alloc(T, n)` 返回 `Result([]T, AllocError)`（经回调分配、`n=0` 分配 1 字节、失败或回调返回 `.none` 时 tag=1 且 `err=OutOfMemory`）、`allocator.dupe(T, slice)`（经回调分配 + `llvm.memcpy` 复制）、`allocator.realloc(slice, n)`（经回调重分配，失败保留原切片）与 `allocator.free(slice|ptr)`（经回调释放）；`std.ArrayList` 与 `std.ArrayListUnmanaged` 的分配/重分配/释放同样经其分配器回调；支持作为函数参数/变量传递；`Allocator` 其他静态方法或实例方法报错。
- 标准库容器：内置 `std.ArrayList(T)`，支持 `std.ArrayList(T).init(allocator)`、`append(v)`、`appendSlice(slice)`、`clearRetainingCapacity()`、`pop()`（返回 `Optional(T)`）、`insert(index, v)`、`get(index)`、`set(index, v)`、`first()`、`last()`、`orderedRemove(index)`、`swapRemove(index)`（返回被移除元素）、`ensureTotalCapacity(n)`、`ensureUnusedCapacity(additional)`、`resize(new_len, value)`（均返回 `Result(void, AllocError)`）、`shrinkRetainingCapacity(new_len)`、`deinit()`、`toOwnedSlice()`（返回 `Result([]T, AllocError)`）与 `.items` 字段；列表布局为 `{ptr, len, cap, allocator}`，容量不足时按倍增策略 `realloc`，插入/删除使用 `llvm.memmove` 搬移元素。
- 无内置分配器列表：内置 `std.ArrayListUnmanaged(T)`，布局 `{ptr, len, cap}`；支持 `init()`、`append(allocator, v)`、`appendSlice(allocator, slice)`、`clearRetainingCapacity()`、`pop()`、`deinit(allocator)`、`toOwnedSlice(allocator)`、`get(index)`、`set(index, v)`、`first()`、`last()`、`insert(allocator, index, v)`、`orderedRemove(allocator, index)`、`swapRemove(allocator, index)`、`ensureTotalCapacity(allocator, n)`、`ensureUnusedCapacity(allocator, additional)`、`resize(allocator, new_len, value)`、`shrinkRetainingCapacity(allocator, new_len)` 与 `.items` 字段。
- `klang.mod` 仅支持 `module` 与 `version` 两条指令；其它指令报错。
- `klang test`：测试文件 = `*_test.klang` 或 `test/` 目录下的 `.klang`，按独立 klang 程序编译运行，退出码 0 即通过。
- 产物目录 `.klang/out/`：可执行项目生成 `<name>.ll`、`<name>.obj`、`<name>.exe`；仅含 `lib.klang` 且无 `main.klang` 时 `klang build` 生成 `<name>.ll`、`<name>.obj` 与静态库 `<name>.lib`（Windows）或 `<name>.a`（其他平台，`zig ar rcs`），不要求 `main` 函数（模块路径最后一段为 `<name>`）；`klang run` 仍要求 `main.klang`。
- 后端：`src/codegen.zig` 生成 LLVM IR 文本（结构体命名类型、切片 `{ptr,i64}`、`Result`/`Optional` 标签结构、接口 `%klang.iface.*`/`%klang.vtable.*`、vtable 全局与 thunk、`switch` 分支链、`for` 循环与 defer 清理、整数转换范围检查），`src/llvm_c.zig` 通过 LLVM-C API 解析、验证、运行优化 pass 并生成目标文件，`src/driver.zig` 调用 `zig cc` 链接。
- 构建参数：`build`/`run`/`test` 支持 `-Doptimize=Debug|ReleaseSafe|ReleaseFast|ReleaseSmall`（默认 `Debug`，分别使用 LLVM codegen 级别 0/2/3/2 与 pass 串 `mem2reg,instcombine<no-verify-fixpoint>,simplifycfg`/`default<O2>`/`default<O3>`/`default<O2>`）与 `-Dtarget=<arch>-<os>[-<abi>]`（支持 `x86_64`/`x86`/`aarch64`/`arm`/`riscv64`/`wasm32`；`linux`/`windows`/`macos`/`freestanding`；`gnu`/`musl`/`none`/`msvc`）；显式目标通过 LLVM-C 初始化 X86/AArch64/ARM/RISCV/WebAssembly 目标并用 `zig cc -target <target>` 链接；非法参数或未知目标报错。
- 工具链命令：`klang vet` 对当前项目（含依赖）执行解析与语义检查但不写产物；`klang doc [pkg]` 输出当前项目、子包或依赖包的声明签名；`klang list` 输出模块版本、`require` 与 `alias` 映射；`klang mod download` 校验本地依赖缓存并更新 `klang.lock`（不联网）；`klang mod tidy` 扫描项目（含测试文件）`import`，删除未使用的 `require`/`alias`，规范化重写 `klang.mod` 并校验缓存刷新 `klang.lock`（不联网补齐缺失依赖）。

## 非目标（当前里程碑不做）

comptime 解释器对字符串/数组/结构体/`switch`/`for`/`defer` 与运行时变量的求值、泛型函数在 comptime 上下文的调用、comptime 值参数用于泛型结构体/接口声明、任意 comptime 表达式作为数组长度（仅字面量或函数 comptime 值参数）、泛型接口作为 `where` 约束（`where T: GenericIface(args)`）、关联类型的动态分发、嵌套 `Self`（切片/数组/`Optional`/`Result`/函数类型内）的动态分发与动态接口值运行时具体类型校验、在泛型函数体内显式命名 `Self.Item`、联网下载/注册表与 `klang get` 网络拉取、语义化版本范围求解（仅精确版本）、Git 依赖、签名校验、并发下载、`build.klang`、库产物的跨模块链接消费、线程/协程、`ArrayList` 的 `swapRemove` 之外更完整的标准库容器方法与 `ArrayListUnmanaged`、跨模块 ABI、`klang mod tidy` 联网补齐缺失依赖；静态方法仅支持非泛型结构体且不支持 comptime 静态方法、泛型类型实参需显式写出且仅支持类型表达式（不支持省略或推断类型实参）；使用关联类型的接口仅支持静态分发；`Interface.from` 第二参数支持指向具体值的指针或具体值本身；闭包按引用捕获与捕获变量可变性（当前按值捕获且捕获副本不可变）、捕获型闭包作为 `Allocator.init` 回调（回调需非捕获）；赋值与函数参数位置的元组解构（仅声明语句支持）；用户态栈切换协程、跨目标线程/任务运行。

## 命令

- 构建：`zig build`
- 构建参数示例：`klang build -Doptimize=ReleaseFast`、`klang build -Dtarget=aarch64-linux`
- 全量门禁（单元 + CLI 端到端）：`zig build test`
- Zig 源码格式检查：`zig fmt --check src tests build.zig`
- 运行示例：在 `examples/hello` 下执行 `../../zig-out/bin/klang run`（Windows 为 `..\..\zig-out\bin\klang.exe run`）
- LLVM 依赖：读取环境变量 `LLVM_LIB_DIR`（未设置时回退 `C:\Users\hello\scoop\apps\llvm\current\lib`）；构建会链接 `LLVM-C.lib` 并把 `LLVM-C.dll` 安装到 `zig-out/bin/`。
- 门禁全绿后允许本地提交：`git add -A && git commit -m "..."`；**禁止 `git push`**。

## 禁忌

- 禁止推送远程仓库、禁止 `push --force`、禁止 `reset --hard` 丢弃改动。
- 禁止跳过或弱化测试断言来换取绿灯；断言只许加强。
- 禁止新增 Zig 标准库与 LLVM-C 之外的外部依赖。
- 禁止破坏已冻结决策：无分号、产物目录 `.klang/out/`、`klang.mod` 指令集、`usize/isize` 为 64 位、无类型整数字面量变量推断 `i64`。
- 禁止混入与当前目标无关的重构。

## 分层

- `src/lexer.zig`：词法，输出 Token（含注释、关键字、运算符、整数/字符串字面量、`=>`/`..`/`...`/`&`/`|`、`interface`/`comptime`/`where`）与诊断。
- `src/ast.zig`：语法树结构（结构体/错误集/接口声明、类型表达式、复合字面量、索引/切片/范围、`switch`/`for`/`if` 表达式、泛型 AST 克隆与类型参数替换）。
- `src/parser.zig`：语法分析，拒绝分号与不支持结构；处理换行分隔语句、接收者方法语法、接口方法签名、`comptime`/`where` 参数、`if` 表达式、`pub` 顶层声明、`import` 路径与限定类型/复合字面量/`where` 约束。
- `src/packages.zig`：多模块子包发现与声明登记、按别名/完整路径/默认版本解析 `import`、未知包/重复别名/根包导入/循环依赖检测、跨包限定名解析与内部名称改写、跨包私有访问诊断。
- `src/lock.zig`：`klang.lock` 渲染/解析与依赖文件集合 SHA-256 哈希。
- `src/mod.zig`：`klang.mod` 解析与校验（`module`/`version`/`require`/`alias`）与产物名推导。
- `src/main.zig`：CLI 参数解析、`KLANG_PATH` 环境解析与退出码。
- `src/sema.zig`：类型检查、作用域、结构体/错误集/接口/`Result`/`Optional` 类型解析、接口满足检查与 vtable 记录、泛型模板注册/约束检查/单态化、跨文件 `pub` 可见性检查、自定义迭代器协议检查与 `for` 展开记录、整数转换语义、左值与可变性、穷尽性检查、返回路径、调用解析（记录到 `Checked`）。
- `src/codegen.zig`：LLVM IR 文本生成（结构体/数组/切片/指针、`Result`/`Optional` 标签结构、接口值/vtable/thunk/动态调用、泛型特化函数、整数转换、`switch`/`for`/`if` 表达式控制流、自定义迭代器循环、defer、`printf`/`puts` 降级）。
- `src/llvm_c.zig`：LLVM-C API 绑定：解析 IR、验证、优化、生成目标文件。
- `src/fmt.zig`：规范化格式化与行级 LCS diff（支持 `pub`、`import` 与分组导入、分组导入路径字典序排序、既有语法）。
- `src/driver.zig`：`build`/`run`/`test`/`get`/`fmt` 工具链流程；递归收集根目录与子包文件、加载本地缓存依赖与传递依赖、生成/校验 `klang.lock`、按文件报告诊断、`klang test` 链接同模块库文件、子包与外部依赖文件。
- `src/main.zig`：CLI 参数解析、`KLANG_PATH` 环境解析与退出码。
- `tests/e2e.zig`：调用已安装 `zig-out/bin/klang` 的 CLI 端到端用例。
- `docs/spec-v1.1.md`：语言规范归档。
