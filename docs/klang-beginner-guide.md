# klang 语言入门规范 v0.1（菜鸟文档）

> 这是一份写给第一次接触 klang 的同学看的“人话版”语言规范。  
> 正式规范在 [spec-v1.1.md](spec-v1.1.md)（内容版本为 v0.1），那里有每条规则的编号、诊断、ABI 和验收断言；本文负责把同样的规则讲清楚、配例子。  
> 两者冲突时，以正式规范为准。

---

## 0. 怎么用这份文档

- 完全没写过 klang：从第 1 章开始顺序读，先跑起第一个程序。
- 已经会别的语言（C / Zig / Rust / Go）：先看第 2 章语法速查，再跳到关心的章节。
- 想照着写代码：重点看第 3～15 章的例子，每段代码都可以复制到 `.klang` 文件里试。
- 遇到报错：先看第 17 章“新手常见错误清单”，再回正式规范查具体规则。

**版本提醒**：规范已定稿但当前编译器还在实现中的功能，本文会用“（实现中）”标出来。主要包括：`thread_local`、统一调度器 `std.runtime` 与栈式 `std.task`、`build.klang` 的 `std.Build` API、`klang mod download` 联网预下载、`klang fmt` 100 列折行、错误标签哈希 ID、位运算与移位、`for` 仅内建源与 `std.iter` 新消费方式、`if` 只能作语句（第 5.1 节）、`enum`/`union`/`union(enum)` 类型（第 4.8～4.10 节）。看到这些内容时先理解语义，不要惊讶于当前编译器还没全部支持。

klang 的核心性格可以用一句话记住：

> **显式优先，隐式付费。** 类型写出来、错误写出来、分配写出来、清理写出来、接口构造写出来。

---

## 1. 第一个程序与运行命令

一个最小的 klang 程序长这样：

```klang
// hello.klang
fn main() Result(struct {}, ProcessError) {
    std.io.println("Hello, klang!")
    return .{ .ok = .{} }
}
```

逐行解释：

- `fn main() Result(struct {}, ProcessError)`：程序的唯一入口。`main` 没有参数，返回 `Result`，成功时载荷是空结构体 `struct {}`，失败时错误类型是内置的 `ProcessError`。
- `std.io.println("Hello, klang!")`：调用标准库打印一行。
- `return .{ .ok = .{} }`：明确告诉编译器“我成功了”。klang 没有“函数末尾自动成功返回”的魔法，`main` 每条路径都要显式返回。
- 注意每行末尾**没有分号**。klang 用换行分隔语句，写 `;` 会直接语法错误。

常用命令：

```bash
klang build                              # 构建当前项目
klang run                                # 构建并运行
klang test                               # 运行测试文件
klang build -Doptimize=ReleaseFast       # 选择优化级别
klang build -Dtarget=aarch64-linux       # 交叉构建到指定目标
klang fmt                                # 格式化代码
```

本章先记住两件事：**入口签名固定**，**语句没有分号**。

---

## 2. 语法速查（先记住这些）

### 2.1 语句与注释

- 注释：`//` 到行尾。
- 语句之间用换行分隔，没有分号。
- 二元运算符或后缀运算符必须和左边操作数写在同一行；如果觉得太长，用括号包起来或拆成局部变量。

```klang
const total: i32 = a +
    b                       // 错误：加号和左侧不在同一行

const total2: i32 = (a
    + b)                    // 可以：括号内部允许换行
```

### 2.2 运算符优先级（从高到低）

| 优先级 | 运算符 | 说明 |
|---|---|---|
| 1 | `()` `[]` `.` 调用 | 括号、索引、字段、函数调用 |
| 2 | `-` `!` `~` `&` `*`（一元） | 取负、逻辑非、按位取反、取地址、解引用 |
| 3 | `*` `/` `%` | 乘、除、取余 |
| 4 | `+` `-` | 加、减 |
| 5 | `<<` `>>` | 左移、右移 |
| 6 | `&` | 按位与 |
| 7 | `^` | 按位异或 |
| 8 | `|` | 按位或 |
| 9 | `<` `<=` `>` `>=` | 大小比较 |
| 10 | `==` `!=` | 相等比较 |
| 11 | `&&` | 逻辑与（短路） |
| 12 | `||` | 逻辑或（短路） |

复合赋值支持 `=`、`+=`、`-=`、`*=`、`/=`、`%=`、`&=`、`|=`、`^=`、`<<=`、`>>=`。

### 2.3 字面量

```klang
const dec: i32 = 42
const hex: u32 = 0xFF_00
const bin: u32 = 0b1010_0101
const flt: f64 = 3.14
const text: []const u8 = "hello\n\t\"world\"\\\0"
const yes: bool = true
const no: bool = false
```

- 整数支持十进制、`0x` 十六进制、`0b` 二进制和下划线分隔。
- 浮点数必须带小数点，也可以写指数形式。
- 字符串转义只支持 `\n`、`\t`、`\r`、`\"`、`\\`、`\0`。
- 没有期望类型的整数字面量默认是 `i64`，浮点字面量默认是 `f64`；字符串字面量类型是 `[]const u8`。

### 2.4 关键字

`fn`、`const`、`var`、`return`、`if`、`else`、`while`、`defer`、`true`、`false`、`struct`、`error`、`switch`、`for`、`as`、`break`、`continue`、`interface`、`comptime`、`where`、`pub`、`import`、`extern`、`enum`、`union`，以及（实现中）`thread_local`。

### 2.5 类型写法速览

```klang
i8 i16 i32 i64 i128
u8 u16 u32 u64 u128
f16 f32 f64 f128
bool
usize          // 固定为 u64
isize          // 固定为 i64
struct {}      // 空结构体，唯一值写 .{}
[N]T           // 长度为 N 的数组
[]T []const T  // 切片（可变 / 只读）
*T *const T    // 指针（可变 / 只读）
(T1, T2)       // 元组
fn(T1, T2) R   // 函数类型
error{A, B}    // 错误集
enum { red, green }            // 枚举
union { a: i32, b: f32 }       // 无标签联合
union(enum) { none, some: i32 } // 带标签联合
```

记住：**数组是 `[N]T`，不是 `[T; N]`**；**没有 `void`**，空的东西统一写 `struct {}` 和 `.{}`。

---

## 3. 变量、常量与作用域

### 3.1 必须写类型

```klang
const answer: i32 = 42       // 常量：不可重新赋值
var counter: i32 = 0         // 变量：可以重新赋值
counter = counter + 1
```

- `var` / `const` 必须写成 `名字: 类型 = 值`。
- 不允许省略类型让编译器猜：

```klang
const x = 1                  // 错误：缺少显式类型
var y = 0                    // 错误：缺少显式类型
```

- 类型声明不是变量，不写 `: type`：

```klang
const Point = struct { x: i32, y: i32 }   // 正确
const BadPoint: type = struct { ... }     // 错误写法
```

### 3.2 作用域：不许遮蔽外层变量

```klang
var x: i32 = 1
{
    x = 2                    // 正确：给外层变量重新赋值
}
{
    const x: i32 = 3         // 错误：内部作用域不允许重新声明外部的 x
    std.io.println(x)
}
```

规则：

- 块、`if`/`else`、`while`、`for` 体、`switch` 捕获分支、闭包体都是内部作用域。
- 内部作用域禁止声明与任何外层作用域同名的变量；函数参数、`for` 绑定、`switch` 捕获、闭包参数也算声明。
- 同一作用域内重复声明同名变量也报错。
- 并列的兄弟作用域各自声明同名变量没问题。
- 对已声明的 `var` 重新赋值（包括在内部作用域给它赋值）是合法的。

### 3.3 `undefined`：只给未初始化的 `var` 用

```klang
var buf: [4096]u8 = undefined
buf[0] = 65                  // 对字段或索引赋值后，视为已初始化
std.io.println(buf[0])

var x: i32 = undefined
x = 7                        // 整体赋值后，视为已初始化
```

- `undefined` **只能**出现在 `var name: T = undefined` 里。
- `const x: i32 = undefined`、把 `undefined` 当函数参数、返回值、结构体字段、数组元素，或塞进表达式里，全部报错。
- 读取未初始化变量会报 `use of uninitialized variable '...'`。
- 分支按路径敏感检查：

```klang
var value: i32 = undefined
if (cond) {
    value = 1
} else {
    value = 2
}
// 两条路径都赋值了，这里可以读
std.io.println(value)
```

如果某个继续执行的分支没有赋值，后面读取就会报错。复合赋值（如 `x += 1`）等于先读后写，对未初始化变量使用同样报错。

---

## 4. 类型、结构体与容器

### 4.1 基础类型

- 有符号整数：`i8`、`i16`、`i32`、`i64`、`i128`
- 无符号整数：`u8`、`u16`、`u32`、`u64`、`u128`
- 浮点数：`f16`、`f32`、`f64`、`f128`
- 布尔：`bool`，只有 `true` / `false`
- `usize` 固定等于 `u64`，`isize` 固定等于 `i64`（所有目标平台一致）
- `void` 不存在：类型位置写 `void` 或值位置写 `void` 都会报未定义。

### 4.2 空结构体 `struct {}`

klang 没有 `void`，所有“没有载荷/没有返回值”的场景统一用空结构体：

```klang
fn log(msg: []const u8) struct {} {
    std.io.println(msg)
    return .{}
}

const empty: struct {} = .{}
var e: struct {} = .{}
e = empty
```

限制：

- 可以是变量类型、函数返回值、`Result(struct {}, E)` 的 ok 载荷、接口方法返回值。
- 不能做命名结构体的字段、函数参数、数组/切片/指针/元组元素、`Optional` 载荷、容器元素。
- 空结构体字面量 `.{}` 不能带字段。
- `.{}` 在需要其他具体类型时（例如结构体字面量）也可以作为简写，由上下文决定类型。

### 4.3 命名结构体

```klang
const Point = struct {
    x: i32,
    y: i32,
    pub label: []const u8,
}

fn main() Result(struct {}, ProcessError) {
    const p: Point = Point{ .x = 1, .y = 2, .label = "origin" }
    std.io.println(p.x)
    return .{ .ok = .{} }
}
```

- 字段必须写明类型。
- 结构体是**值语义**：赋值、传参、返回都会复制一份值。
- 结构体字面量字段顺序随意，但必须写全、不能重复。
- 递归结构体必须通过指针或切片间接，不能直接包含自己。
- `pub` 字段可以从其他文件/包访问；非 `pub` 字段只在定义文件内可访问。

### 4.4 数组、切片与字符串

```klang
const arr: [4]i32 = .{ 1, 2, 3, 4 }
const s: []const i32 = arr[0..]        // 数组退化为切片
const first: i32 = arr[0]
const n: usize = arr.len
```

- `[N]T` 是固定长度数组，`N` 必须是编译期常量。
- `[]T` 是可变切片，`[]const T` 是只读切片；切片本质是“指针 + 长度”的视图，不拥有元素内存。
- `str` 是 `[]const u8` 的预声明别名，字符串字面量类型就是 `[]const u8`。
- 支持索引 `a[i]`、切片 `a[start..end]`、`.len`。
- 数组可以自动退化为切片；`[]T` 可以退化为 `[]const T`。
- 数组/切片/字符串在索引或切片越界时，运行时输出 `error: index out of bounds` 并以退出码 1 结束。

### 4.5 指针

```klang
var value: i32 = 10
const p: *i32 = &value          // 取地址
const q: *const i32 = p         // *i32 可隐式转 *const i32
std.io.println(*p)              // 解引用
*p = 20                         // 通过可变指针写入
// *q = 30                      // 错误：只读指针不能写
```

- `*T` 可读写，`*const T` 只读。
- 不能对临时值取地址。
- 指针到结构体可以用 `p.field` 自动解引用；指针到数组/切片/字符串也支持索引、切片、`.len`。

### 4.6 元组与解构

```klang
const pair: (i32, []const u8) = (1, "one")
std.io.println(pair.0)
std.io.println(pair.1)

const (a, b): (i32, []const u8) = pair   // 声明时解构必须写类型
var x: i32 = 0
var y: i32 = 0
(x, y) = (3, 4)                          // 赋值时解构
std.io.println(x + y)
```

- 元组元素不能是 `struct {}`。
- 用 `.0`、`.1` 访问；支持 `.0.1` 这样的嵌套数字字段。
- 声明语句解构必须写 `: (T1, T2)` 类型注解；赋值位置解构不写类型。
- 解构模式里可以用 `_` 忽略某一项，例如 `const (_, second): (i32, i32) = pair`。

### 4.7 函数类型与闭包

```klang
fn double(x: i32) i32 {
    return x * 2
}

const f: fn(i32) i32 = double
const result: i32 = f(21)        // 42

fn makeAdder(base: i32) fn(i32) i32 {
    return fn(x: i32) i32 {
        return x + base          // 按引用捕获外层变量 base
    }
}
```

- 函数类型写作 `fn(T1, T2) R`。
- 具名函数、非捕获函数字面量、捕获函数字面量都可以作为函数值。
- 闭包按**引用**捕获外层局部变量；捕获可变变量后，闭包里赋值会写回外层；捕获不可变变量后赋值会报错 `cannot assign to captured constant`。
- 泛型函数当函数值时必须显式写出类型实参，例如 `f(i32)`，且函数要有运行时参数。

### 4.8 `enum` 枚举（学 Zig）

（实现中：当前编译器尚未实现 `enum` 类型。）

```klang
const Color = enum {
    red,
    green,
    blue,
}

const c: Color = Color.red
std.io.println(c)                          // Color.red

const n: u32 = c.toInt()                   // 显式取底层整数
const back: Result(Color, CastError) = Color.fromInt(1)
```

带底层类型和显式值：

```klang
const Status = enum(u8) {
    ok = 0,
    warn = 10,
    err,           // 自动接在 warn 后面：11
}
```

规则：

- `enum` 至少一个字段；字段名不能重复；可选底层整数类型，缺省是 `u32`。
- 字段值可写 `= 整数`；不写时第一个是 0，后面每个是前一个 + 1；值必须在底层类型范围内且不能重复。
- 构造值写 `Color.red`；在已知期望是枚举类型的位置也可简写 `.red`（`.field` 的期望类型是错误集时仍表示错误标签）。
- 枚举与整数之间、不同枚举之间都不能隐式转换；需要转换就调 `c.toInt()` 和 `Color.fromInt(n)`，后者返回 `Result(Color, CastError)`，未声明的值返回 `.err = .Overflow`。
- 同一种枚举可以 `==`、`!=`，不能比大小；`switch` 枚举必须穷尽所有字段或写 `else`。
- 枚举可以当结构体字段、数组元素、参数、返回值，也可以写方法。

### 4.9 `union` 无标签联合（学 Zig）

（实现中：当前编译器尚未实现 `union` 类型。）

```klang
const Value = union {
    int: i64,
    float: f64,
}

var v: Value = Value{ .int = 42 }
std.io.println(v.int)

v = Value{ .float = 3.5 }
std.io.println(v.float)
```

要点：

- `union` 至少一个字段；每个字段必须写类型；字段不能是 `struct {}`；字段可以有 `pub`，可见性规则和结构体一样。
- 无标签联合没有运行时标签：所有字段共用同一块存储，谁最近被初始化或赋值，谁就是“活动字段”。
- 初始化 `U{ .field = value }` 必须且只能写一个字段；写入 `u.field = value` 会切换活动字段。
- 读取不是当前活动字段 = 未定义行为，编译器不会帮你检查。需要安全判断请用下一节的 `union(enum)`。
- 不能对无标签联合 `switch`，也不能用 `==` / `!=` 比较。
- 递归包含自己时必须经过指针或切片。
- 布局：字段都在偏移 0，大小按最大字段算（按最大对齐向上取整），适合和 C 的 union 对齐。

### 4.10 `union(enum)` 带标签联合（学 Zig）

（实现中：当前编译器尚未实现通用 `union(enum)` 类型；`Result`/`Optional` 是 prelude 的专用内建形式。）

```klang
const Shape = union(enum) {
    none,
    circle: f64,
    rect: (f64, f64),
}

fn area(s: Shape) f64 {
    return switch (s) {
        .none => 0.0,
        .circle => |r| 3.14159 * r * r,
        .rect => |p| p.0 * p.1,
    }
}
```

构造与字段访问：

```klang
var s: Shape = Shape{ .circle = 2.0 }
const r: f64 = s.circle             // 当前标签是 circle，读取成功
s = Shape{ .rect = (3.0, 4.0) }     // 切换标签为 rect
std.io.println(s.rect.0)
```

规则：

- `union(enum)` 自动生成一个枚举标签，变体声明顺序就是标签顺序（默认标签值从 0 开始）；默认标签底层类型 `u32`，也可以写 `union(enum(u8))`。
- 变体分两种：`name: T` 是带载荷变体（`T` 不能是 `struct {}`）；只写 `name` 是单元变体（没有载荷）。
- 字面量必须且只能初始化一个变体：带载荷写 `U{ .field = value }`，单元变体写 `U{ .field }`；给单元变体写 `= value` 或给带载荷变体漏写 `= value` 都会报错。
- `switch` 必须穷尽所有变体或写 `else`；带载荷变体用 `=> |v|` 捕获载荷，单元变体不能捕获。
- 直接读 `s.field` 会在运行时检查当前标签；标签不匹配输出 `error: invalid union field access` 并以退出码 1 结束。给带载荷字段赋值会把标签切换成该字段；单元字段不能赋值。
- 不能对带标签联合用 `==` / `!=`；需要比较就用 `switch` 展开。
- 布局：标签在偏移 0，载荷区按最大载荷对齐放在标签后面；全部是单元变体时没有载荷区；递归必须经过指针或切片。
- `Result(T, E)` 和 `Optional(T)` 在规范里用 `union(enum)` 语法描述，但由编译器使用专用布局（标签是 `i8`，偏移固定），其它自己声明的 `union(enum)` 使用上面的通用布局。

---

## 5. 控制流：if、while、for、switch、defer

### 5.1 `if`：只能当语句

（实现中：当前编译器仍允许 `if` 作表达式，规范要求改成只能作语句。）

```klang
const flag: bool = true

if (flag) {
    std.io.println("yes")
} else {
    std.io.println("no")
}

var n: i32 = -5
var abs: i32 = 0
if (n < 0) {
    abs = -n
} else {
    abs = n
}
```

规则：

- `if` **只能作语句**，不能作表达式，也没有三元运算符。
- 条件必须是 `bool`；两个分支必须是 `{ ... }` 块，`else if` 就是 `else` 后面再接一个 `if` 语句。
- 下面这些写法全部非法：

```klang
const abs: i32 = if (n < 0) -n else n      // 错误：if 不能在表达式位置
return if (a > b) a else b                 // 错误：if 不能直接返回
std.io.println(if (flag) 1 else 2)         // 错误：if 不能当参数
```

- 需要根据条件得到一个值时：要么像上面一样先声明带类型的 `var` 再在分支里赋值，要么使用可以作表达式的 `switch`。
- 分支不产生值，所以不需要两个分支类型一致；分支块内声明的变量和 `defer` 只在该分支作用域生效。

### 5.2 `while`、`break`、`continue`

```klang
var i: usize = 0
while (i < 3) {
    i += 1
    if (i == 2) {
        continue
    }
    if (i == 3) {
        break
    }
    std.io.println(i)
}
```

`break` / `continue` 只能在循环里用；循环体内声明的 `defer` 在离开该次迭代作用域时执行。

### 5.3 `for`：只认内建源，极简、无协议

klang 的 `for` 是一个很朴素的内建控制流语句，只支持以下**内建迭代源**：

- 数组 `[N]T`
- 切片 `[]T` / `[]const T`
- 字符串/字节切片 `[]const u8`（`str`）
- 整数范围 `a..b`（左闭右开，`a` 和 `b` 是同一整数类型）

```klang
const xs: [3]i32 = .{ 10, 20, 30 }
for xs as x: i32 {
    std.io.println(x)
}

for xs as x: i32, idx: usize {
    std.io.println(x)
    std.io.println(idx)
}

const n: usize = 3
for 0..n as i: usize {
    std.io.println(i)
}
```

规则：

- 元素绑定必须写类型，索引绑定（如果写了）必须写 `usize`。
- **`for` 绑定不允许写 `_`**，不能像元组解构那样忽略元素。
- 索引是编译器独立计数的，从 0 开始逐次加 1。
- 没有隐式 `.iter()`，没有隐式索引魔法。
- **没有任何迭代协议、接口或展开规则**：`for` 不会调用 `iterate()` 或 `next()`，不识别用户自定义类型，也不识别 `interface` 值。
- **`std.iter.Iterator(T)` 与组合子的结果不能直接塞进 `for`**。要遍历它们，请用 `while` 显式调用 `next()`（见第 12 章）；或者先物化成切片/数组，再用 `for`。

```klang
for std.iter.filter(xs, isEven) as x: i32 {   // 错误：for 只支持内建源
    std.io.println(x)
}
```

自定义类型的遍历方式就是最普通的 `while` + 索引 + 函数：

```klang
var i: usize = 0
while (i < xs.len) {
    const x: i32 = xs[i]
    std.io.println(x)
    i += 1
}
```

范围细节：如果写成 `a..b` 且 `a >= b`，循环体一次都不执行。遍历数组/切片/字符串时，循环次数按开始时的长度决定。

### 5.4 `switch`：整数范围、标签穷尽与载荷捕获

```klang
const n: i32 = 5
const name: []const u8 = switch (n) {
    1...3 => "small",
    4...6 => "medium",
    else => "large",
}
std.io.println(name)
```

- 整数分支支持单个字面量以及闭区间 `a...b`（注意是三个点，表示包含两端）。
- 整数 `switch` 必须有 `else`，分支不能重复或重叠。
- `switch` 可以匹配错误标签、`Result` 的 `ok`/`err`、`Optional` 的 `some`/`none`，必须穷尽或写 `else`。
- 用 `=> |name|` 捕获载荷：

```klang
const r: Result(i32, ParseError) = parse(text)
const value: i32 = switch (r) {
    .ok => |v| v,
    .err => |e| return .{ .err = e },
}
```

`switch` 既可以是表达式，也可以是语句；作表达式时所有非 `return` 分支类型一致。

### 5.5 `defer`：离开作用域时逆序清理

```klang
fn work(allocator: std.mem.Allocator) Result(struct {}, AllocError) {
    const mem: Result([]u8, AllocError) = allocator.alloc(u8, 16)
    const buf: []u8 = switch (mem) {
        .ok => |b| b,
        .err => return .{ .err = .OutOfMemory },
    }
    defer allocator.free(buf)          // 离开函数时自动执行
    buf[0] = 65
    return .{ .ok = .{} }
}
```

- `defer` 在离开当前块时执行，顺序与声明**相反**（后声明的先执行）。
- `return`、`break`、`continue`、到达块末尾、错误路径退出，都会先执行尚未执行的 `defer`。
- **没有 `errdefer`**。错误路径需要做的清理，要么统一放到 `defer`，要么在 `err` 分支里显式写清楚。

---

## 6. 位运算与移位

（实现中：当前编译器尚未补齐这些运算符，规范已定稿。）

klang 支持按位与 `&`、按位或 `|`、按位异或 `^`、按位取反 `~`、左移 `<<`、右移 `>>` 及对应复合赋值 `&= |= ^= <<= >>=`（合称 `& | ^ ~` 与移位）。位运算只适用于整数类型，浮点数、布尔、指针都不行。

```klang
var a: u32 = 0b1010
var b: u32 = 0b0110

const andv: u32 = a & b        // 按位与
const orv: u32 = a | b         // 按位或
const xorv: u32 = a ^ b        // 按位异或
const notv: u32 = ~a           // 按位取反

const left: u32 = a << 1       // 左移
const right: u32 = a >> 1      // 右移

a &= b                         // 复合赋值：等价于 a = a & b
a |= b
a ^= b
a <<= 1
a >>= 1
```

需要记住的细节：

- `&`、`|`、`^` 两边必须是**同一种整数类型**；整数字面量可以被期望类型吸收。
- `~` 是一元运算符，结果为同类型整数的按位取反。
- `<<`、`>>` 左边是整数类型 `T`，右边是整数或整数字面量；结果类型还是 `T`。
- 左移不检查溢出，按位宽取模：高位被丢弃，低位补 0。
- 右移：有符号整数做算术右移（复制符号位），无符号整数做逻辑右移（高位补 0）。
- 移位量在运行时检查：必须满足 `0 <= n < 位宽`。越界或负数会输出 `error: shift amount out of range` 并以退出码 1 结束。编译期能算出移位量时，越界会直接报错。
- 一元 `&` 是取地址，二元 `&` 是按位与；`|` 在表达式里是按位或，在类型里用于错误集并集，在 `switch` 捕获里是 `|name|`，按出现位置区分。

---

## 7. 错误处理与可选值

### 7.1 错误集

错误集是显式声明的错误标签集合：

```klang
const FileError = error{NotFound, PermissionDenied, Io}
const AnyFileError = FileError | error{Timeout}
```

- 错误集不会从函数体自动推断，必须显式写类型。
- 错误标签字面量写作 `.NotFound`，它属于期望错误集里的对应标签。
- 窄错误集可以赋值给包含它全部标签的宽错误集（例如 `FileError` 可以给 `AnyFileError`），反过来不行。
- 不能直接把错误当普通值随便比较；用 `switch` 标签匹配或 `Result` 解包。
- 带详细信息的错误可以定义成带 `tag` 字段的结构体：

```klang
const ParseError = struct {
    tag: error{Empty, InvalidChar},
    pos: usize,
}

fn parse(src: []const u8) Result(i32, ParseError) {
    if (src.len == 0) {
        return .{ .err = .{ .tag = .Empty, .pos = 0 } }
    }
    return .{ .ok = 42 }
}
```

### 7.2 `Result(T, E)`：成功或失败，必须显式拆

```klang
const ParseError = error{Empty, InvalidChar}

fn parse(src: []const u8) Result(i32, ParseError) {
    if (src.len == 0) {
        return .{ .err = .Empty }
    }
    return .{ .ok = 42 }
}
```

构造：

- 成功：`return .{ .ok = 值 }`
- 失败：`return .{ .err = 错误 }`
- 成功载荷是空结构体时：`return .{ .ok = .{} }`

拆包**必须显式**：

```klang
fn process(src: []const u8) Result(i32, ParseError) {
    const r: Result(i32, ParseError) = parse(src)
    const value: i32 = switch (r) {
        .ok => |v| v,
        .err => |e| return .{ .err = e },
    }
    return .{ .ok = value + 1 }
}
```

klang **没有** `try`、`?`、`catch` 这些隐式传播语法。错误要传播，就写 `switch` 再加上 `return .{ .err = ... }`。

常用组合子：

- `Result.isOk(r)` / `Result.isErr(r)` → `bool`
- `Result.unwrapOr(r, 默认值)` → 成功取载荷，失败取默认值
- `Result.toOptional(r)` → 成功 `.some`，失败 `.none`
- `Result.map(r, f)` / `Result.map_err(r, f)` / `Result.or_else(r, f)` / `Result.context(r, ctx)`

### 7.3 `Optional(T)`：有或没有

```klang
const maybe: Optional(i32) = .{ .some = 5 }
const empty: Optional(i32) = .{ .none }

const value: i32 = switch (maybe) {
    .some => |v| v,
    .none => 0,
}
```

- `Optional(T)` 的 `T` 不能是 `struct {}`。
- 同样必须通过 `switch` 显式拆包；数字 0 不会自动变成 `.none`。
- 常用组合子：`Optional.unwrapOr`、`Optional.map`、`Optional.mapOr`、`Optional.isSome`、`Optional.isNone`。
- `Optional` 与 `Result` 是两个独立类型，不会互相隐式转换。

### 7.4 `main` 与内置 `ProcessError`

可执行项目入口只有一种合法签名：

```klang
fn main() Result(struct {}, ProcessError) {
    return .{ .ok = .{} }
}
```

`ProcessError` 是内置固定结构：

```klang
struct {
    tag: error{Usage, NotFound, Io, Failed},
    code: u8,
    message: []const u8,
}
```

- 成功写 `return .{ .ok = .{} }`；进程退出码 0。
- 失败写 `return .{ .err = .{ .tag = .NotFound, .code = 2, .message = "file not found" } }`。
- 返回 `.err` 时，运行时先刷新 stdout 并重定向到 stderr，再输出 `error: <Tag>: <message>`，以 `code` 退出（`code` 为 0 时按 1 处理）。
- `main` 必须每条路径显式返回；裸 `return` 或无返回路径都报错。
- 业务错误（`ParseError`、`FileError` 等）必须在 `main` 里显式映射成 `ProcessError`，没有隐式转换。
- `fn main() struct {}`、`fn main() i32`、带参数的 `main` 全部非法。

---

## 8. 函数、方法与接口

### 8.1 函数：签名写全、返回路径写全

```klang
fn add(a: i32, b: i32) i32 {
    return a + b
}

fn log(msg: []const u8) struct {} {
    std.io.println(msg)
    return .{}
}
```

- 参数和返回值类型都必须显式写；不写返回值时等价于返回 `struct {}`。
- 支持递归和先调用后定义（同一模块内）。
- 返回非 `struct {}` 类型的函数，必须在所有可能继续的路径上显式 `return`，否则报 `missing return in function '...'`。
- 返回 `struct {}` 的函数可以执行到函数体末尾，隐式返回 `.{}`。

### 8.2 方法：没有 `impl`，方法就是首参带类型的普通函数

klang 没有类、没有 `impl` 块、没有方法重载。方法只是“第一个参数是接收者的普通函数”：

```klang
const Counter = struct {
    value: i32,
}

fn (self: *Counter) inc() struct {} {
    self.value += 1
    return .{}
}

fn main() Result(struct {}, ProcessError) {
    var c: Counter = Counter{ .value = 0 }
    c.inc()                       // 等价于 inc(&c)
    std.io.println(c.value)       // 1
    return .{ .ok = .{} }
}
```

- `fn (self: T) name(...)` 和 `fn name(self: T, ...)` 完全等价。
- 任何模块都可以给任何类型写函数，没有孤儿规则、没有“同包才能写”的约束。
- `x.f()` 的查找顺序：当前模块 → 导入模块 → 显式写 `mod.f(x)`。若多个候选项无法唯一确定会报歧义错误，此时写显式模块路径。
- 接收者首参是 `*T` 且接收者是可变左值时，自动取地址；首参是值类型而接收者是指针时，自动解引用。
- 静态方法写作 `fn Type.name(...)`；泛型结构体静态方法必须带 `comptime` 参数；`comptime fn Type.name(...)` 只能在编译期调用。

### 8.3 接口：先声明，再显式 `from` 构造

```klang
interface Greeter {
    fn greet(self: *Self) []const u8
}

const Person = struct {
    name: []const u8,
}

fn (self: *Person) greet() []const u8 {
    return self.name
}

fn main() Result(struct {}, ProcessError) {
    var p: Person = Person{ .name = "klang" }
    const g: Greeter = Greeter.from(Person, &p)
    std.io.println(g.greet())
    return .{ .ok = .{} }
}
```

接口的要点：

- `interface` 只声明方法签名（和关联类型 `type Item`），不存数据，不支持继承。
- 方法签名里的 `Self` 表示“将来实现这个接口的具体类型”。
- 动态接口值必须通过 `Interface.from(T, value)` **显式构造**，不存在从 `T` 到接口的隐式转换。
- 传 `*T` / `*const T` 时，接口共享原来的具体值；传具体值 `T` 时，运行时会堆拷贝一份并由接口值持有。
- 构造时会检查 `T` 的方法集：方法名、接收者形式（`*Self`、`*const Self`、`Self`）、参数、返回类型都要匹配，不满足就报 `type '...' does not satisfy interface '...'`。
- 动态调用走 vtable；如果接口值非法（空 data 或未知 vtable），运行时输出 `error: invalid interface value` 并以退出码 1 结束。
- 关联类型写法：

```klang
interface Container {
    type Item
    fn get(self: *const Self, index: usize) Self.Item
}
```

- 接口方法签名里 `Self` 可以出现在指针、切片、数组、`Optional`、`Result`、函数类型里，动态调用时 thunk 会做对应转换。

### 8.4 `where` 静态约束：结构化匹配，不需要写 `implements`

```klang
interface Ordered {
    fn gt(self: Self, other: Self) bool
}

const Score = struct {
    value: i32,
}

fn (self: Score) gt(other: Score) bool {
    return self.value > other.value
}

fn max(comptime T: type where T: Ordered, a: T, b: T) T {
    if (a.gt(b)) {
        return a
    }
    return b
}
```

- `where T: Interface` 是编译期约束，写在函数签名或类型签名里。
- 调用时编译器检查实参类型 `T` 是否满足接口方法集；满足就直接单态化调用，不产生 vtable，也不需要写 `implements`。
- 约束只能引用前面的 `comptime` 类型参数，目标必须是接口（可带泛型实参）。
- 本版本 `where` 限制：一个参数只能写一个约束、只支持单个类型参数与单个接口约束；多约束、联合约束、值参数约束属于非目标，写了会报错。
- `where T: GenericInterface(args)` 可以先实例化泛型接口再检查。

### 8.5 泛型：写 `comptime` 参数，编译期单态化

泛型函数：

```klang
fn identity(comptime T: type, value: T) T {
    return value
}

const a: i32 = identity(i32, 7)
const b: i32 = identity(7)        // 也可由实参推断 T
```

泛型结构体：

```klang
const Box = struct(comptime T: type, comptime N: i32) {
    items: [N]T,
}

const b: Box(i32, 3) = Box{ .items = .{ 1, 2, 3 } }
```

泛型接口：

```klang
interface Mapper(comptime T: type) {
    fn map(self: *Self, value: T) T
}
```

要点：

- 泛型参数写在 `comptime` 后面；类型参数写 `: type`，值参数写具体类型（例如 `comptime N: i32`）。
- 调用时可显式写全部类型/值实参，也可省略并从运行时实参推断；推断不唯一就报错。
- 单态化在编译期完成，运行时没有类型对象、没有动态分发（显式构造的接口除外）。
- 泛型结构体字面量可省略类型实参 `Box{ ... }`，由字段值推断；推断不出来会报错。
- 泛型函数当函数值使用时必须显式写类型实参，例如 `f(i32)`，并且函数要有运行时参数。

---

## 9. comptime：编译期计算

`comptime` 是“让编译器帮你先算”，它是**部分求值**，不是宏，也不会生成字符串拼接代码。

```klang
comptime fn square(x: i32) i32 {
    return x * x
}

fn main() Result(struct {}, ProcessError) {
    const n: i32 = comptime square(5)     // 编译期算成 25
    std.io.println(n)
    return .{ .ok = .{} }
}
```

- `comptime fn` 只能在编译期上下文调用，运行时调用报错。
- `comptime 表达式` 在语义分析阶段求值并替换成常量。
- 类型函数用返回类型 `type` 写；`Result` 和 `Optional` 本身就是预定义的类型函数，定义在 `src/std/prelude.klang`，由编译器做内建 lowering。
- 编译期能做的：整数/布尔/浮点/字符串、局部变量与赋值、`if`/`while`/`for`/`switch`/`return`/`break`/`continue`/`defer`、算术/位运算/移位/比较/逻辑、数组/结构体/元组字面量与访问、调用 `comptime fn` 与纯函数、泛型调用与值参数。
- 编译期循环最多 100000 次，超了报 `comptime loop iteration limit exceeded`。
- 局部 `const`/`var` 的初始化、简单赋值、复合赋值会做常量传播；嵌套字段/索引路径与元组解构赋值也可传播。一旦运行时赋值、取可变地址后被写入、或对捕获变量赋值，常量会失效，后续 `comptime` 引用报 `not a compile-time constant`。
- 标准库中支持在编译期求值的函数白名单：`std.string.eql`、`startsWith`、`endsWith`、`contains`、`trim`；`std.iter.count`、`any`、`all`、`fold`（源支持常量数组、常量字符串、整数范围；谓词/归约函数支持命名纯函数）。
- 常见编译期错误：循环超限、除零 `division by zero in comptime expression`、整数溢出 `integer overflow in comptime expression`。

comptime 与泛型配合就是 klang 的“类型参数 + 约束”体系，不需要宏系统。

---

## 10. 内存与分配器

klang **没有隐式堆分配**。需要堆内存时，必须显式传入一个 `std.mem.Allocator`，并显式释放。

### 10.1 内置 `std.heap.page_allocator`

```klang
fn main() Result(struct {}, ProcessError) {
    const allocator: std.mem.Allocator = std.heap.page_allocator
    const mem: Result([]u8, AllocError) = allocator.alloc(u8, 16)
    const buf: []u8 = switch (mem) {
        .ok => |b| b,
        .err => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "out of memory" } },
    }
    defer allocator.free(buf)         // 离开函数时释放
    buf[0] = 65
    std.io.println(buf[0])
    return .{ .ok = .{} }
}
```

`Allocator` 常用方法（都要求显式传参）：

- `alloc(T, n)` → `Result([]T, AllocError)`：分配 `n` 个 `T`，`n=0` 时分配 1 字节。
- `dupe(T, slice)` → `Result([]T, AllocError)`：分配并复制切片。
- `realloc(slice, n)` → `Result([]T, AllocError)`：调整大小，失败时保留原切片。
- `free(slice)` → `struct {}`：释放内存。
- 失败统一返回 `.err = .OutOfMemory`，`AllocError` 是内置错误集 `error{OutOfMemory}`。

也可以自定义分配器：

```klang
const allocator: std.mem.Allocator = std.mem.Allocator.init(
    ctx,
    allocFn,      // fn(*u8, usize) Optional(*u8)
    freeFn,       // fn(*u8, *u8) struct {}
    reallocFn,    // fn(*u8, *u8, usize) Optional(*u8)
)
```

### 10.2 资源清理习惯

- 分配后马上 `defer allocator.free(...)`。
- 错误路径清理不要依赖 `errdefer`（不存在）：要么放进 `defer`，要么在 `err` 分支显式写清理逻辑。
- 用 `Result` 传播错误时，每个 `switch` 的 `.err` 分支都是你显式做清理或返回错误的位置。

### 10.3 容器：`std.ArrayList` 与 `std.ArrayListUnmanaged`

```klang
var list: std.ArrayList(i32) = std.ArrayList(i32).init(allocator)
defer list.deinit()
```

- `std.ArrayList(T)` 自带 allocator，适合大多数新手场景。
- `std.ArrayListUnmanaged(T)` 不存 allocator，每个需要分配的方法都要显式传 `allocator`：
  `append(allocator, v)`、`deinit(allocator)` 等。
- 常用方法：`append`、`appendSlice`、`pop`、`get`、`set`、`first`、`last`、`indexOf`、`contains`、`insert`、`orderedRemove`、`swapRemove`、`reverse`、`clearRetainingCapacity`、`ensureTotalCapacity`、`ensureUnusedCapacity`、`resize`、`shrinkRetainingCapacity`、`toOwnedSlice`；`.items` 是当前元素的切片视图。
- 元素类型 `T` 不能是 `struct {}`。
- 需要分配的方法在容量不足时返回 `.err = .OutOfMemory`；索引越界是运行时错误。

---

## 11. 类型转换

klang 没有 `@intCast`、`@truncate` 这类编译器魔法，所有转换都是标准库函数，写在目标类型上：

```klang
const x: i32 = -1
const r: Result(i64, CastError) = i64.from(x)      // 检查范围，返回 Result
const v: i64 = switch (r) {
    .ok => |n| n,
    .err => 0,
}

const small: u8 = u8.truncate(x)                   // 明确有损：截断到窄类型
const bits: u32 = u32.bitCast(f32.from(1.5))       // 同宽位模式重解释（需同宽）
const wrapped: u8 = u8.wrap(300)                   // 按模截断，不检查
```

四类转换的区别：

| 函数 | 适用类型 | 检查 | 返回 |
|---|---|---|---|
| `T.from(x)` | 整数↔整数、整数↔浮点、浮点↔浮点 | 检查范围 | `Result(T, CastError)` |
| `T.truncate(x)` | 同类整数或同类浮点，目标更窄 | 不检查，高位丢弃 | `T` |
| `T.bitCast(x)` | 同宽整数↔整数、整数↔浮点、浮点↔浮点 | 无检查，位模式重解释 | `T` |
| `T.wrap(x)` | 仅整数，目标不宽于源 | 无检查，按模截断 | `T` |

细节：

- `CastError = error{Overflow}`。
- `T.from` 从浮点转整数时向零截断；`NaN`、无穷或截断后越界都返回 `.Overflow`；浮点窄化在无法表示有限值时返回 `.Overflow`。
- `truncate` 目标必须比源窄；`wrap` 目标不能比源宽；`bitCast` 两边位宽必须相同。不满足会编译报错。
- 普通赋值不会帮你做数值类型转换：`const a: i64 = i32Value` 不会编译通过，请显式 `i64.from`。

---

## 12. 标准库速查

### 12.1 `std.io.print` / `std.io.println`

```klang
std.io.print("不换行")
std.io.println("换行")
```

`println` 在 `print` 基础上追加 `\n`。支持打印：字符串/字节切片、`bool`、所有整数（含 128 位）、所有浮点、错误集标签、命名结构体（`Name{ .f = v }`）、空结构体（`struct {}`）、元组、`Optional`（`some(v)`/`none`）、`Result`（`ok(v)`/`err(e)`）、非 `u8` 数组/切片、指针、函数值、接口值和 `Allocator`。嵌套字符串会加双引号并转义；不支持的类型会在编译期报错。

### 12.2 `std.string`

```klang
const s: []const u8 = "  hello  "
std.io.println(std.string.eql("a", "a"))
std.io.println(std.string.startsWith("klang", "kl"))
std.io.println(std.string.endsWith("klang", "ng"))
std.io.println(std.string.contains("klang", "an"))
const pos: Optional(usize) = std.string.indexOf("klang", "ang")
const trimmed: []const u8 = std.string.trim(s)     // 去首尾 ASCII 空白
```

参数必须是字符串或字节切片，否则报错；`trim` 不分配新内存，返回原切片的子视图。

### 12.3 `std.time`

```klang
const sec: i64 = std.time.timestamp()
const nano: i64 = std.time.nanoTimestamp()
const ms: i64 = std.time.millis()
std.time.sleep(10)                                // 休眠 10 毫秒
```

`sleep` 参数必须为非负整数毫秒。时间 API 基于平台时间函数，跨平台封装在标准库内部。

### 12.4 `std.iter`：组合子返回标准库迭代器，用 `while` 消费

（实现中：当前编译器仍在使用旧的 `for` 展开方式，规范要求迁移到下面的模型。）

`std.iter` **不是** `for` 的协议，它返回标准库迭代器类型 `std.iter.Iterator(T)`。用 `while` 显式调用 `next()`：

```klang
fn isEven(v: i32) bool {
    return v % 2 == 0
}

fn main() Result(struct {}, ProcessError) {
    const items: [4]i32 = .{ 1, 2, 3, 4 }
    var it: std.iter.Iterator(i32) = std.iter.filter(items, isEven)
    var done: bool = false
    while (!done) {
        const next: Optional(i32) = it.next()
        switch (next) {
            .some => |v| {
                std.io.println(v)
            },
            .none => {
                done = true
            },
        }
    }
    return .{ .ok = .{} }
}
```

常见组合子：

- `std.iter.zip(a, b)` → `std.iter.Iterator((A, B))`，长度取较短者
- `std.iter.enumerate(src)` → `std.iter.Iterator((usize, T))`
- `std.iter.filter(src, pred)` → `std.iter.Iterator(T)`
- `std.iter.map(src, f)` → `std.iter.Iterator(U)`
- `std.iter.take(src, n)` / `std.iter.skip(src, n)` → `std.iter.Iterator(T)`
- 归约：`fold`、`any`、`all`、`count`
- 查找：`find`、`position`、`last`、`nth`

源只支持内建源（数组、切片、字符串、整数范围）或其他 `std.iter.Iterator(...)`；**不要**尝试给自定义类型实现 `iterate()`/`next()` 协议，也不要指望 `for` 直接遍历迭代器。

需要物化时用 `toSlice`：

```klang
const allocator: std.mem.Allocator = std.heap.page_allocator
const out: Result([]i32, AllocError) = std.iter.toSlice(allocator, it)
const nums: []i32 = switch (out) {
    .ok => |s| s,
    .err => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "out of memory" } },
}
defer allocator.free(nums)
for nums as v: i32 {              // 物化成切片后，可以用 for
    std.io.println(v)
}
```

`toSlice` 会耗尽迭代器并复制全部元素，返回值由调用方拥有，记得 `defer allocator.free`。

### 12.5 其他常用标准库

- `std.ArrayList(T)` / `std.ArrayListUnmanaged(T)`：见第 10.3 节。
- `std.mem.Allocator` / `std.heap.page_allocator`：见第 10 章。
- 并发相关 `std.thread`、`std.sync`、`std.task`、`std.coroutine`、`std.async`：见第 13 章。
- 内置错误类型：`ProcessError`、`CastError`、`AllocError`、`ThreadError`、`TaskError`、`CoroutineError`、`AsyncError`。

---

## 13. 并发：线程、任务、协程、异步

klang 没有 `go`、`async`、`await` 关键字，线程和协程都是标准库能力。

### 13.1 `std.thread`：普通 OS 线程

```klang
fn worker(x: i32) Result(struct {}, ThreadError) {
    std.io.println(x)
    return .{ .ok = .{} }
}

fn main() Result(struct {}, ProcessError) {
    const spawned: Result(Thread, ThreadError) = std.thread.spawn(worker, .{ 7 })
    const t: Thread = switch (spawned) {
        .ok => |v| v,
        .err => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "spawn failed" } },
    }
    const joined: Result(struct {}, ThreadError) = t.join()
    switch (joined) {
        .ok => |_| {
            return .{ .ok = .{} }
        },
        .err => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "join failed" } },
    }
}
```

- `std.thread.spawn(worker, args)` 要求 `worker` 返回 `Result(struct {}, E)`，`args` 是与参数匹配的元组，返回 `Result(Thread, ThreadError)`。
- `Thread.join()` 返回 `Result(struct {}, ThreadError)`，只报告线程等待是否成功，不传播 worker 载荷。
- `Thread.detach()` 分离线程，返回 `struct {}`。
- 共享数据请用 `std.sync` 的锁/原子/通道显式同步；`wasm32` 与 `freestanding` 目标不允许使用并发原语。
- 注意 `.ok => |_|` 里的 `_` 是捕获通配，不是类型标注；`for` 绑定不能用 `_`。

### 13.2 `thread_local`（实现中）

```klang
thread_local var counter: usize = 0
```

- 只能在顶层声明，只能修饰 `var`，必须显式类型和初始化表达式。
- 每个线程有自己的独立副本，线程之间互不可见。
- 不能在函数内声明，不能 `thread_local const`，不能对线程局部变量取地址跨线程传递。

### 13.3 `std.task` 与统一调度器 `std.runtime`（实现中）

规范要求 `std.task` 与 `std.async` 共享 `std.runtime` 调度器，任务使用用户态栈：

```klang
fn work(x: i32) Result(i32, TaskError) {
    return .{ .ok = x * 2 }
}

fn main() Result(struct {}, ProcessError) {
    const spawned: Result(Task(i32), TaskError) = std.task.spawn(work, .{ 21 })
    const t: Task(i32) = switch (spawned) {
        .ok => |v| v,
        .err => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "spawn failed" } },
    }
    const joined: Result(i32, TaskError) = t.join()
    const value: i32 = switch (joined) {
        .ok => |v| v,
        .err => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "join failed" } },
    }
    std.io.println(value)          // 42
    return .{ .ok = .{} }
}
```

- `std.task.spawn(worker, args)` 的 worker 返回 `Result(T, E)`，返回 `Result(Task(T), TaskError)`。
- `Task(T).join()` 返回 `Result(T, TaskError)`，成功时传播 worker 的 ok 载荷。
- `Task(T).isDone()` 返回 `bool`。
- 当前实现还是旧的固定线程池，需要按规范接入统一调度器。

### 13.4 `std.coroutine`：栈式协程

```klang
fn worker() Result(struct {}, CoroutineError) {
    std.coroutine.yield()
    return .{ .ok = .{} }
}

fn main() Result(struct {}, ProcessError) {
    const started: Result(Coroutine, CoroutineError) = std.coroutine.start(worker, .{})
    const c: Coroutine = switch (started) {
        .ok => |v| v,
        .err => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "create failed" } },
    }
    c.resume()
    c.resume()
    std.io.println(c.isDone())       // true
    return .{ .ok = .{} }
}
```

- `start` 只创建协程、不执行；首次 `resume()` 开始执行，直到 `yield()` 或返回。
- `yield()` 暂停当前协程并切回调用 `resume()` 的一方；协程返回后 `isDone()` 为 `true`，再次 `resume()` 不执行函数体。
- 支持目标：Windows 用 Fiber；`x86_64-linux-gnu` 用 ucontext；`x86_64-linux-musl`、`aarch64-linux-musl`、`riscv64-linux-musl`、`x86-linux-musl`、`arm-linux-musl` 用对应架构内嵌汇编；macOS 用内嵌汇编；`wasm32`/`freestanding` 不支持。

### 13.5 `std.async`：Future 组合子（实现中）

- `std.async.Future(T)` 是泛型类型，`T` 不能是 `struct {}`。
- `std.async.start(worker, args)` → `Future(T)`。
- 组合子：`std.async.map`、`std.async.andThen`、`std.async.join`、`std.async.race`。
- `std.async.run(fut)` → `Result(T, AsyncError)`。
- 规范要求它们运行在 `std.runtime` 统一调度器上，与 `std.task` 混用；当前实现是独立 OS 线程，需迁移。
- 没有 `async fn` / `await` 语法；`AsyncError = error{AsyncFailed}`。

### 13.6 `std.sync`：同步原语

- `std.sync.Mutex`：`init`、`lock`、`unlock`、`tryLock`、`deinit`。
- `std.sync.RwLock`：`init`、`lockRead`、`unlockRead`、`lockWrite`、`unlockWrite`、`deinit`（多读者、单写者、写者优先）。
- `std.sync.Condvar`：`init`、`wait(mutex)`、`signal`、`broadcast`、`deinit`。
- `std.sync.Atomic(T)`：`init`、`load`、`store`、`fetchAdd`、`fetchSub`、`swap`、`fetchAnd`、`fetchOr`、`fetchXor`、`cmpxchg`；所有操作 `seq_cst`；`T` 支持 ≤128 位整数与 `f16`/`f32`/`f64`；位运算 fetch 只支持整数；128 位原子用内部自旋锁串行化。
- `std.sync.Channel(T)`：`init()` 无界 / `init(capacity)` 有界，`send`、`trySend`、`receive`、`tryReceive`、`close`、`len`、`isEmpty`、`isClosed`；`T` 不能是 `struct {}`。
- `wasm32`/`freestanding` 目标使用上述类型会报错。

---

## 14. 模块、包与依赖

### 14.1 项目目录长什么样

```text
myapp/
  klang.mod            # 项目清单：模块路径、版本、依赖、别名
  klang.lock           # 自动生成的锁文件（不要手写）
  main.klang           # 可执行入口（存在则构建可执行文件）
  lib.klang            # 库（可选，可与 main.klang 共存）
  build.klang          # 可选：用 klang 代码描述复杂构建
  helper.klang         # 同模块的其他源文件
  test/
    math_test.klang    # 测试文件
  net/
    http.klang         # 子包 net
  .klang/out/          # 构建产物目录（自动生成）
```

- 根目录所有非测试 `.klang` 文件属于同一个模块，共享顶层命名空间，重名会报错。
- 同一模块里 `pub` 顶层声明自动相互可见，**不需要 import**；非 `pub` 只在定义文件内可见。
- 根目录下的普通子目录（排除 `test/` 和产物目录）各自是一个子包，子包不需要自己的 `klang.mod`。
- 子包内规则相同：同包 `pub` 跨文件自动可见。
- 跨文件/跨包访问要求声明带 `pub`，否则报私有访问错误。
- `main.klang` 和 `lib.klang` 可以同时存在；没有 `main.klang` 的库项目不要求 `main` 函数，但 `klang run` 仍要求有 `main.klang`。
- 测试文件是 `*_test.klang` 或 `test/` 下的 `.klang`；`klang test` 会把每个测试文件独立编译运行，任一失败整体非零退出。

### 14.2 同一模块内怎么访问

同模块 `pub` 声明自动可见，直接写名字：

```klang
// helper.klang
pub fn twice(x: i32) i32 {
    return x * 2
}

// main.klang
fn main() Result(struct {}, ProcessError) {
    std.io.println(twice(21))       // 不需要 import
    return .{ .ok = .{} }
}
```

### 14.3 子包与跨包访问

子包的别名取目录名最后一段，文件按文件名访问：

```klang
import "my.net"
import "my.net.http"
import "my.net.http.client"

const a: i32 = net.http.client.getTimeout()
```

- 路径必须用双引号字符串字面量，完整模块路径也统一加引号。
- 路径不能为空、不能带转义、不能带版本段（不能写 `/v1/` 或 `@v2`）。
- 先查 `klang.mod` 的 `alias`；命中别名就解析到对应「模块路径 + 版本」；不命中则把路径当完整模块路径取默认版本。
- 如果某模块在 `klang.mod` 里只有别名、没有默认版本，用完整路径导入会报错，必须使用别名。
- 不同版本的同名模块类型不互通，不能用 `v1` 的对象冒充 `v2` 的对象。
- 依赖图不能出现环（包括子包之间的环），否则报 `circular module dependency`。
- 根包可以被子包导入，二者互相引用按规范例外处理，不算循环依赖。

### 14.4 `klang.mod`：一眼看懂

```klang
module github.com/user1/myapp
version v1.0.0

require (
    github.com/user1/http v1.2.3
    github.com/user1/http v2.0.0 as http2
)

alias (
    http2 = github.com/user1/http v2.0.0
)
```

- `module` 是模块路径，`version` 是本模块版本。
- `require` 支持单行和块形式；同一模块多次出现时，后续必须写 `as <别名>`。
- 版本可以写精确版本，也可以写范围：`^1.2.3`、`~1.2.3`、`>=1.0.0`、`>1.0.0`、`<=2.0.0`、`<2.0.0`、`1.x`、`1.2.x`、`*`。
- 依赖可以指定 Git 源：`git <url>` 或 `git <url> ref <ref>`。
- `alias` 显式声明别名到「模块路径 + 版本」的映射；别名不能和模块路径最后一段冲突。
- 未知指令、重复 `module`/`version`、非法路径/别名/版本都会报错。
- `require` 里的版本范围怎么选：单范围取最高匹配；精确版本与范围共存且精确版本满足全部约束时采用精确版本；多个范围取满足全部约束的最低版本；无共同版本报 `dependency conflict for '...'`。

### 14.5 `klang.lock` 与缓存

- `klang.lock` 由工具链自动生成，记录模块路径、版本和依赖文件集合的 SHA-256 哈希（`h1:` 前缀），**不要手改**。
- 构建时会校验哈希，缓存内容被改过会报 `lock hash mismatch`。
- 缓存默认在 `~/.klang`，可用环境变量 `KLANG_PATH` 改位置；每个版本独立目录 `${KLANG_PATH}/pkg/mod/<module>/<version>/`。
- 版本目录下有 `src/` 时源码根是 `src/`，否则是版本目录本身。
- 离线时只会用已有缓存和锁文件；缓存缺失报 `missing package '...' in klang_path`。

### 14.6 注册表与签名（网络依赖）

需要拉远程依赖时，设置：

- `KLANG_REGISTRY=<base_url>`：包地址 `<base_url>/mod/<module>/@v/<version>.klpkg`，签名 `<version>.sig`，版本列表 `<base_url>/mod/<module>/versions` 与 `versions.sig`。
- `KLANG_REGISTRY_PUBKEY=<64 位十六进制 Ed25519 公钥>`：校验版本列表与包签名，校验失败或缺失公钥直接报错，不会静默跳过。
- 包格式为 `KLANGPKG1`，下载校验通过才写入缓存；缺失的依赖可以并发下载，单个失败不会写缓存。
- 当前实现中 `klang mod download` 还是离线校验模式，按规范应支持联网预下载（实现中）。

---

## 15. 构建、格式化与工具链

### 15.1 默认构建与常用参数

```bash
klang build                                  # 默认 Debug
klang run
klang test
klang build -Doptimize=ReleaseSafe
klang build -Doptimize=ReleaseFast
klang build -Doptimize=ReleaseSmall
klang build -Dtarget=aarch64-linux          # 交叉构建
klang build -Dlto                           # 启用 LTO
```

- 优化级别默认 `Debug`；`ReleaseSafe`/`ReleaseSmall` 使用 `default<O2>`，`ReleaseFast` 使用 `default<O3>`；Debug 使用 `mem2reg,instcombine<no-verify-fixpoint>,simplifycfg`。
- 支持的目标架构：`x86_64`、`x86`、`aarch64`、`arm`、`riscv64`、`wasm32`；OS：`linux`、`windows`、`macos`、`freestanding`；ABI：`gnu`、`musl`、`none`、`msvc`。
- `arm-linux-musl` 会自动映射成 `arm-linux-musleabihf`。
- `-Dlto` 会把未使用的内部函数删掉并输出 `.klang/out/<name>.bc`。
- 增量缓存位于 `.klang/out/<name>.cache`，保存源文件、依赖、产物名、优化级别、目标、LTO 和链接库的指纹；输入没变就跳过解析/检查/代码生成/链接。
- `wasm32`/`freestanding` 目标不能使用线程、任务、异步、互斥锁/读写锁/条件变量/通道、协程。
- Windows 目标会把 stdout/stderr 切换到二进制模式，换行统一为 `\n`。

### 15.2 可选 `build.klang`（实现中）

只在多目标、C 互操作、资源打包、自定义链接等复杂构建时才需要 `build.klang`；它是普通 klang 代码，不是新的 DSL：

```klang
pub fn build(b: *std.Build) struct {} {
    const target: std.Build.Target = b.standardTargetOptions(.{})
    const exe: std.Build.Artifact = b.addExecutable(.{
        .name = "myapp",
        .root_source_file = "main.klang",
        .target = target,
    })
    b.installArtifact(exe)
    return .{}
}
```

- 本版本冻结的 `std.Build` API：`std.Build.Target`、`std.Build.Artifact`、`b.standardTargetOptions`、`b.addExecutable`、`b.installArtifact`。
- `build.klang` 由工具链作为宿主程序编译运行，产物仍然写到 `.klang/out/`。
- 当前编译器还在使用旧的 stdout 指令协议（`name`/`optimize`/`target`/`extra-exe`/`link-lib`），按规范会迁移到上面的 `std.Build` 模型（实现中）。

### 15.3 命令行工具一览

| 命令 | 作用 |
|---|---|
| `klang build` | 构建当前项目到 `.klang/out/` |
| `klang run` | 构建并运行可执行文件 |
| `klang test` | 发现并运行测试文件 |
| `klang fmt` / `klang fmt -d` / `klang fmt -w` | 格式化 / 显示差异 / 写回 |
| `klang vet` | 只做解析和语义检查，不写产物 |
| `klang get` | 校验本地缓存并重写锁文件 |
| `klang get <module>@<version> [as <alias>]` | 拉取/校验指定版本并更新清单与锁文件 |
| `klang mod tidy` | 清理未使用依赖、补齐缺失依赖、规范化清单 |
| `klang mod download` | 按规范预下载全部依赖（实现中：当前离线校验缓存） |
| `klang doc [pkg]` | 输出声明签名 |
| `klang version` | 输出版本信息 |
| `klang list` | 列出依赖树与别名映射 |

### 15.4 格式化规则

- 缩进 4 空格；左花括号不换行；运算符两侧空格；逗号后空格。
- 行宽上限 100 列，超宽按确定性规则折行（实现中，当前格式化器尚未实现 100 列折行）。
- 无分号；import 分组并按字典序排序。
- 不提供风格选项；格式化是幂等的：格式化两次结果一样。

### 15.5 编译错误怎么看

- 文件级错误格式：`<path>:<line>:<col>: error: <message>`。
- 命令行级错误格式：`error: <message>`。
- 编译/构建失败时 stdout 通常为空，错误在 stderr，退出码为 1。
- 运行时失败路径（越界、非法接口值、移位越界、`main` 返回 `.err`）会输出对应 `error: ...` 并以约定的非零退出码结束。

---

## 16. 进阶背景（了解即可）

这一章写给以后要看懂 IR、ABI 或调试信息的同学，初学可以跳过，遇到再回来查。

- 基础类型：`bool` 内存占 1 字节；`usize`/`isize` 在所有平台上固定 64 位；指针宽度跟目标平台走；切片和 `str` 是 `{ptr, i64}`。
- 结构体/元组：字段按声明顺序排列、不重排，按自然对齐插入填充；空结构体大小 0、对齐 1；C ABI 的 `extern` 结构体布局与目标平台 C 编译器一致。
- `Result(T, E)`：两个载荷位 + 一个 `i8` tag，`0=ok`、`1=err`；`Optional(T)` 是 `i8` tag + 载荷，`0=none`、`1=some`；空载荷位置用 `i8` 占位。
- `enum`/`union`/`union(enum)`：`enum` 大小等于底层整数（默认 `u32`）；无标签 `union` 所有字段共享偏移 0，大小按最大字段对齐向上取整；`union(enum)` 标签在偏移 0，载荷区按最大载荷对齐接在后面，全部为单元变体时省略载荷区。
- 接口值：`{ptr data, ptr vtable}`；vtable 按接口声明顺序放方法函数指针；关联类型绑定到具体类型后生成对应 vtable/thunk。
- 函数值：`{ptr code, ptr env}`；内部 klang 函数带一个隐藏的 `env` 首参，`main` 和 `extern fn` 没有。
- `std.mem.Allocator` 是 `{ctx, alloc_fn, free_fn, realloc_fn}` 四个指针。
- C 互操作：`extern fn` 声明或导出 C ABI 函数；`extern klang fn` 声明内部 klang ABI 库函数；`link-lib` 消费静态库。
- 内联汇编：`asm("模板")` 或 `asm("模板", "约束", 操作数...)`；输出操作数必须是可变左值且至多一个，约束数量必须与操作数匹配。
- 调试信息：Debug 构建生成 DWARF，能在调试器里看局部变量、`Result` 的 tag/载荷、接口值具体类型。
- 错误标签的 ABI 值是 `i32`，规范要求用标签名 UTF-8 的 32 位 FNV-1a 哈希（实现中，当前按注册顺序编号）。
- 内存安全边界：悬垂指针解引用、整数除零、有符号最小整数除 `-1`、有符号整数溢出、运行时不可编译期求值的常量引用等属于未定义或诊断情形，写代码时应主动避免。

---

## 17. 新手常见错误清单

| 现象/报错 | 原因 | 怎么改 |
|---|---|---|
| `semicolons are not allowed in klang` | 行尾写了 `;` | 删掉分号，用换行分隔语句 |
| `if is a statement and cannot be used as an expression` | 把 `if` 当表达式用（赋值右值、`return`、函数参数等） | 改成 `if` 语句在分支里给 `var` 赋值，或改用 `switch` 表达式 |
| `duplicate enum value` / `enum value out of range` | 枚举字段值重复或超出底层类型范围 | 改显式标签值或改底层整数类型 |
| `cannot switch on untagged union` | 对无标签 `union` 用了 `switch` | 改用 `union(enum)`，或用普通 `if` / 字段判断 |
| `error: invalid union field access` | 读取 `union(enum)` 字段时当前标签不是该字段 | 先用 `switch` 匹配变体再取载荷 |
| `unit variant '...' does not accept a payload value` | 给单元变体写了 `= value` | 单元变体只写 `U{ .field }` |
| `variable declaration '...' requires an explicit type annotation` | `var x = 1` / `const x = 1` | 写成 `var x: i32 = 1` / `const x: i32 = 1` |
| `tuple destructuring requires an explicit type annotation` | `const (a, b) = pair` | 写成 `const (a, b): (i32, i32) = pair` |
| `for item binding '...' requires an explicit type` | `for xs as x` 或 `for xs as _: i32` | 写 `for xs as x: i32`，不要用 `_` |
| `type '...' is not a builtin iterable` | 对用户类型、接口值或 `std.iter.Iterator(T)` 用了 `for` | 改用 `while` 显式循环或先 `toSlice` 物化 |
| `redeclaration of '...' in inner scope is not allowed` | 内层块重新声明了外层同名变量 | 改个名字，或去掉类型只做赋值 |
| `'undefined' is only allowed as uninitialized placeholder of a 'var' declaration` | 在 `const`、参数、返回值、字段里用了 `undefined` | 只在 `var name: T = undefined` 里用 |
| `use of uninitialized variable '...'` | 读取前还没在所有路径上初始化 | 先赋值，确保分支都覆盖 |
| `undefined type 'void'` / `undefined identifier 'void'` | 使用已移除的 `void` | 改用 `struct {}` 和 `.{}` |
| `missing return in function '...'` | 非 `struct {}` 函数存在没返回的路径 | 所有路径显式 `return` |
| `missing return value in function returning 'Result(struct {}, ProcessError)'` | `main` 里写了裸 `return` | 写清楚 `return .{ .ok = .{} }` 或 `.err` |
| `main must return 'Result(struct {}, ProcessError)'` | 入口签名不对 | 改成规范唯一签名 |
| `cannot assign to immutable variable '...'` | 给 `const` 赋值 | 需要修改就用 `var` |
| `cannot assign to captured constant` | 闭包给捕获的不可变变量赋值 | 外层改成 `var` |
| `expected type '...', found '...'` | 类型不匹配或做了不允许的隐式转换 | 用 `T.from`/`truncate`/`bitCast`/`wrap` 显式转换 |
| `operator '...' requires integer operands` | 对浮点/布尔/指针做位运算或移位 | 只用整数；浮点用算术运算 |
| `shift amount out of range` | 移位量 < 0 或 ≥ 位宽 | 保证移位量在 `[0, 位宽)` 内 |
| `type '...' does not satisfy interface '...'` | 接口 `from` 时方法签名不完全匹配 | 对齐接收者形式、参数、返回类型与 `Self` |
| `error: index out of bounds` | 数组/切片索引越界或切片逆序 | 检查下标与长度；切片保证 `start <= end` |
| `error: invalid interface value` | 接口值为空 data 或未知 vtable | 只用合法 `Interface.from` 构造接口值 |
| `not a compile-time constant` | `comptime` 引用了运行时才确定的值或已失效的捕获变量 | 改成运行期代码，或不要对该变量运行时赋值 |
| `std.iter.map function must not return struct {}` | `map` 回调返回空结构体 | 让回调返回有载荷的类型 |
| `unknown Allocator method '...'` | 调用了不存在的 Allocator 方法 | 只用规范列出的 `alloc`/`dupe`/`realloc`/`free` |
| `not supported on wasm32/freestanding targets` | 目标平台不支持线程/协程/同步原语 | 换目标平台或去掉相关代码 |

额外注意：

- 字符串字面量本身就是 `[]const u8`，不要写 `str` 之外的多余包装。
- 接口不会自动转换：`const g: Greeter = p` 是错的，要写 `Greeter.from(Person, &p)` 或 `Greeter.from(Person, p)`。
- 没有 `try` / `?` / `catch`，错误传播必须显式 `switch` + `return`。
- 没有 `errdefer`，错误清理必须显式写。
- 数组是 `[N]T`，不是 `[T; N]`。
- 泛型参数要写 `comptime`，约束只能写一个 `where T: Interface`；更多约束当前不支持。
- `T.from` 返回 `Result`，不是直接返回 `T`，别写 `const a: i64 = i64.from(x)`。
- 接口值传 `&value` 共享原值，传 `value` 会堆拷贝；注意生命周期。

---

## 18. 练习路线

按顺序做，每步都能独立运行：

1. **Hello 与算术**：写 `main` 打印 `1 + 2 * 3`，体会入口签名、无分号和显式返回。
2. **变量与作用域**：写一个外层 `var x: i32`，在内部块里给它赋值，再故意在内部重新声明同名变量观察报错。
3. **结构体与方法**：定义 `Point` 结构体，写 `fn (self: *Point) move(dx: i32, dy: i32)` 修改字段，打印结果。
4. **`for` 与 `while`**：分别用 `for` 遍历数组、字符串和 `0..n` 范围；写一个不用 `for` 的 `while` 索引循环。
5. **`switch` 与 `Result`**：实现 `parse(src: []const u8) Result(i32, ParseError)`，在 `main` 里用 `switch` 拆包并映射为 `ProcessError`。
6. **`Optional` 与 `std.iter`**：用 `std.iter.filter` 返回 `std.iter.Iterator(i32)`，用 `while` + `next()` 消费并打印偶数；再用 `toSlice` 物化一次，改用 `for` 遍历。
7. **接口**：定义 `Greeter` 接口和 `Person` 类型，用 `Greeter.from(Person, &p)` 构造接口值并调用方法。
8. **泛型与 comptime**：写 `fn max(comptime T: type where T: Ordered, a: T, b: T) T`，给自定义类型实现 `gt`，比较两个值；再用 `comptime fn` 写一个平方函数。
9. **分配器与 `defer`**：用 `std.heap.page_allocator` 分配一段 `[]u8`，写入内容并打印，用 `defer allocator.free` 释放。
10. **类型转换**：分别演示 `i64.from`、`u8.truncate`、`u32.bitCast`、`u8.wrap` 的成功与失败路径。
11. **位运算与移位**：用 `&`、`|`、`^`、`~`、`<<`、`>>` 实现一个简单的掩码提取；观察移位越界报错（规范实现中）。
12. **模块与包**：建一个带 `klang.mod` 的项目，写 `helper.klang`、子包目录和测试文件，运行 `klang test`。
13. **并发**：用 `std.thread.spawn` 启动两个线程，用 `std.sync.Mutex` 保护共享计数器；用 `std.coroutine` 体验 `yield`/`resume`。
14. **枚举与联合（学 Zig）**：定义 `Color` 枚举并用 `switch` 穷尽打印颜色名；定义 `Value = union { int: i64, float: f64 }` 体验无标签联合；定义 `Shape = union(enum) { none, circle: f64, rect: (f64, f64) }`，写 `area` 函数用 `switch` 捕获载荷，并故意读取非活动字段观察运行时错误。

常用验证命令：

```bash
klang run
klang test
klang fmt -d
```

---

## 19. 与正式规范的对应关系

| 本文主题 | 正式规范规则 |
|---|---|
| 词法与语法、注释、字面量 | `R-LEX-001`～`R-LEX-003`、`R-SYN-001`～`R-SYN-003` |
| 表达式、优先级、位运算与移位 | `R-EXPR-001`、`R-EXPR-002` |
| 基础类型、空结构体、结构体、数组/切片、指针、元组、函数值 | `R-TYPE-001`～`R-TYPE-008` |
| 变量、类型声明、可见性、作用域、`undefined`、静态方法 | `R-DECL-001`～`R-DECL-006` |
| `if` 语句、`while`、`for`、`defer`、`switch` | `R-CTRL-004`、`R-CTRL-001`～`R-CTRL-003`、`R-SWITCH-001` |
| `enum`、无标签 `union`、`union(enum)` | `R-TYPE-009`～`R-TYPE-011` |
| 错误集、错误载荷、`Result`、`Optional` | `R-ERR-001`～`R-ERR-003`、`R-OPT-001` |
| 函数、`main`、方法糖 | `R-FN-001`、`R-FN-002`、`R-METH-001` |
| 接口、动态接口值、vtable、关联类型、`where`、运行时校验、嵌套 `Self` | `R-IFACE-001`～`R-IFACE-008` |
| 泛型函数、泛型结构体、`where` 检查与限制 | `R-GEN-001`～`R-GEN-004` |
| comptime 与常量传播、标准库白名单 | `R-CT-001`～`R-CT-004` |
| 分配器、类型转换 | `R-MEM-001`、`R-CAST-001` |
| 线程、`thread_local`、任务、协程、异步、同步 | `R-THREAD-001`、`R-THREAD-002`、`R-TASK-001`、`R-CORO-001`、`R-ASYNC-001`、`R-SYNC-001` |
| 项目结构、模块、包、导入、循环依赖 | `R-MOD-001`、`R-MOD-002`、`R-PKG-001`～`R-PKG-003`、`R-IMPORT-001`、`R-IMPORT-002` |
| 构建、`build.klang`、CLI、格式化、诊断 | `R-BUILD-001`、`R-BUILD-002`、`R-CLI-001`、`R-FMT-001`、`R-DIAG-001` |
| ABI、降级、DWARF、目标平台 | `R-ABI-001`～`R-ABI-005`、`R-LOWER-001`～`R-LOWER-003`、`R-DWARF-001`、`R-TARGET-001` |
| 标准库总契约与打印、容器、字符串、时间、迭代器 | `R-STD-001`～`R-STD-007` |
| 实现差距与验收总清单 | 正式规范附录 15 |

> 再次提醒：规范里标为 `实现中` 的条目（`thread_local`、统一 `std.runtime`/`std.task`/`std.async`、`build.klang` 的 `std.Build`、`klang mod download` 联网、`klang fmt` 100 列、错误标签哈希、位运算与移位、`for` 仅内建源与 `std.iter` 转型）已经写进正式规范，但当前编译器仍在补齐中。写代码遇到它们暂时报错时，请以正式规范附录 15.1 为准。

**一句话总结**：先把类型、错误、分配和返回值写清楚，再写循环和接口；klang 的每一处“显式”，都是为了让你在出错时能直接看出原因。

