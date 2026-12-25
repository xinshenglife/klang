# klang 语言规范 v0.1（AI 可执行规范）

> **规范地位**：本文件是 klang 语言、标准库、工具链与后端降级的唯一规范来源。实现、测试与文档与本文件冲突时，以本文件为准；实现差异必须在规则“实现”字段与状态中如实标注。
>
> **执行方式**：每条语义规则使用唯一编号 `### R-<类别>-<序号>`，并固定包含九个字段：级别、语法、静态语义、动态语义、ABI/降级、诊断、验收、实现、状态。AI 实现规则时必须同时补齐“验收”字段描述的正向与负向自动化用例；缺少任一字段的规则块视为无效规范。

---

## 0. 规范元信息

### 0.1 规则字段定义

| 字段 | 含义 | 可接受值/要求 |
|---|---|---|
| 级别 | 条目约束类型 | `必须`、`禁止`、`未定义`、`诊断` |
| 语法 | 产生式或语法形式 | EBNF 片段；无语法形态写 `无` |
| 静态语义 | 编译期检查、类型规则、约束 | 必须可判定；写清检查时机与条件 |
| 动态语义 | 运行期行为、求值顺序、结果 | 必须可观测；无运行期行为写 `无` |
| ABI/降级 | 布局、调用约定、LLVM 降级要求 | 写数值/顺序/符号规则；无关写 `无` |
| 诊断 | 编译期或运行期错误消息模式 | 写消息原文或模式与触发条件 |
| 验收 | 自动化用例名或断言命令与期望 | 至少一条正向或负向断言 |
| 实现 | 应当承载该规则的源码位置 | 文件或模块路径 |
| 状态 | 规范与实现对齐状态 | `冻结`、`实现中`、`非目标` |

**状态定义**：

- `冻结`：语义已定稿，当前实现可通过验收断言；后续变更需要单独修订规范。
- `实现中`：语义已定稿，但当前实现与规范存在已知差异，必须按本规则补齐实现与测试。
- `非目标`：本版本明确不做，编译器不得以其他方式隐式支持。

### 0.2 裁决记录（2026-12-23 规范重写）

| 冲突项 | 裁决 | 说明 |
|---|---|---|
| 迭代 | `for` 仅支持内建源（数组/切片/字符串/整数范围），零协议、零接口、零展开；自定义迭代用 `while` + `std.iter` 组合子；组合子返回 `std.iter.Iterator(T)` 由 `while` 显式 `next()` 消费，或经 `toSlice` 物化为切片/数组 | 移除语言级迭代协议与接口耦合 |
| `for` 绑定类型 | 必须显式写出类型；`_` 推断禁止 | 与里程碑 113 一致 |
| 隐式转换 | 仅允许 §2.8 白名单；其余禁止 | 取代“无隐式类型转换”的绝对措辞 |
| `T.from` 示例 | 返回 `Result(T, CastError)` | 修正原规范示例类型错误 |
| `build.klang` | 采用 `std.Build` 普通 klang 代码模型，废弃用户级 stdout 指令协议 | 已实现并通过 e2e 验收，见 R-BUILD-002 |
| 任务与调度 | `std.task` 为 `std.runtime` 统一调度器上的栈式协程；`Task(T)` 为泛型句柄 | 已实现并通过 e2e 验收，见 R-TASK-001 / R-ASYNC-001 |
| 多版本与依赖 | `klang.mod` 支持精确版本与语义化版本范围、`git/ref`；锁文件与签名校验为规范行为 | 补齐原规范缺失语法 |
| 后端降级 | §21 改为具体 ABI 与目标矩阵；`thread_local` 定义为顶层存储限定符 | 消除“需要确定”等非规范措辞 |
| 字符串与字面量 | 字符串字面量类型为 `[]const u8`；无期望类型整数字面量默认 `i64`，浮点默认 `f64` | 与已冻结实现约定一致 |
| 位运算与移位 | 支持位运算 `& | ^ ~`、移位 `<< >>` 及复合赋值 `&= |= ^= <<= >>=`；已实现并通过 e2e 验收 | 见 R-EXPR-002 |
| `if` 形态 | `if` 只能作语句，禁止作表达式；需要值时先在分支里赋值或改用 `switch` 表达式 | 减少表达式类型合并与求值顺序歧义，见 R-CTRL-004 |
| `enum` / `union` / `union(enum)` | 参照 Zig 语义新增枚举值、无标签联合与带标签联合；已实现并通过 e2e 验收 | 见 R-TYPE-009～R-TYPE-011 |

### 0.3 术语

- **值绑定**：`var name: T = expr` 与 `const name: T = expr`，必须显式写类型。
- **类型声明**：顶层 `const Name = struct/error/interface/...`，不是值绑定。
- **模块**：项目根目录（含子目录）全部非测试 `.klang` 文件组成的编译单元；目录只是文件路径组成部分，不再单独构成子包。
- **文件**：模块内的导入单位，通过 `from <模块> import <文件路径> as <文件别名>` 显式导入。
- **接口值**：`Interface.from(T, value)` 产生的 `{ptr data, ptr vtable}` 运行时值。

---

## 1. 词法与语法

### R-LEX-001 源文本与标识符

- **级别**：必须
- **语法**：
  ```ebnf
  source      = { token } ;
  identifier  = ( letter | "_" ) { letter | digit | "_" } ;
  keyword     = "fn" | "const" | "var" | "return" | "if" | "else" | "while"
              | "defer" | "true" | "false" | "struct" | "error" | "switch"
              | "for" | "as" | "break" | "continue" | "interface"
              | "comptime" | "where" | "pub" | "import" | "extern" | "thread_local"
              | "enum" | "union" | "unreachable" ;
  ```
- **静态语义**：源文件编码为 UTF-8；标识符仅允许 ASCII 字母、数字、下划线且不得以数字开头；保留字不得作为标识符；`usize`、`isize`、`bool`、`i8`、`u8` 等基础类型名与 `str` 不是保留字，而是预声明名称。
- **动态语义**：无
- **ABI/降级**：无
- **诊断**：
  - `unexpected character '<c>'`：出现词法字符集外字符。
  - `unexpected token`：保留字出现在需要标识符的位置。
- **验收**：
  - 正向：`e2e: lex keywords and identifiers`。
  - 负向：`e2e: lex rejects invalid character`。
- **实现**：`src/lexer.zig`
- **状态**：冻结

### R-LEX-002 注释

- **级别**：必须
- **语法**：
  ```ebnf
  line_comment = "//" { any_character_except_newline } ;
  ```
- **静态语义**：仅支持行注释 `//` 到行尾；注释不产生 token；不存在块注释 `/* ... */`。
- **动态语义**：无
- **ABI/降级**：无
- **诊断**：
  - `unexpected character '/'`：出现 `/` 后既不是 `/` 也不是合法除号表达式。
- **验收**：
  - 正向：`lex comments and semicolon`、`format keeps comments and removes semicolons`（注释被忽略且不参与语法）。
  - 负向：`e2e: reject unsupported language constructs`（`/* ... */` 不产生注释，作为普通运算符 token 导致语法错误）。
- **实现**：`src/lexer.zig`
- **状态**：冻结

### R-LEX-003 字面量

- **级别**：必须
- **语法**：
  ```ebnf
  int_literal    = decimal | "0x" hex_digit { hex_digit | "_" }
                 | "0b" bin_digit { bin_digit | "_" } ;
  decimal        = digit { digit | "_" } ;
  float_literal  = digit { digit | "_" } "." digit { digit | "_" }
                 [ ( "e" | "E" ) [ "+" | "-" ] digit { digit } ] ;
  string_literal = '"' { char | escape } '"' ;
  escape         = "\\" ( "n" | "t" | "r" | "\"" | "\\" | "0" ) ;
  bool_literal   = "true" | "false" ;
  ```
- **静态语义**：整数字面量十进制、`0x` 十六进制、`0b` 二进制，可含下划线但下划线不能出现在前缀后首位；浮点字面量必须包含小数点；字符串字面量解码后类型为 `[]const u8`；支持的转义仅 `\n`、`\t`、`\r`、`\"`、`\\`、`\0`。
- **动态语义**：字面量在运行时求值为对应常量值；字符串为只读字节切片。
- **ABI/降级**：整数字面量按期望类型直接生成对应 LLVM 整数常量；字符串字面量生成私有全局字节数组与 `{ptr, i64}` 切片值。
- **诊断**：
  - `invalid escape sequence in string literal`：字符串包含未列出的转义。
  - `integer literal <n> is out of range for type '<T>'`：整数字面量超出期望类型范围。
- **验收**：
  - 正向：`e2e: run arithmetic and println`、`e2e: run float arithmetic comparisons and println`。
  - 负向：`lex string escape diagnostics`（既有单元测试）。
- **实现**：`src/lexer.zig`
- **状态**：冻结

### R-SYN-001 翻译单元与顶层声明

- **级别**：必须
- **语法**：
  ```ebnf
  file        = { import_decl | top_decl } ;
  import_decl = "import" ( string_literal | "(" { string_literal } ")" ) ;
  top_decl    = [ "pub" ] ( fn_decl | "const" IDENT "=" type_decl
                          | "extern" fn_decl | "comptime" fn_decl ) ;
  type_decl   = "struct" [ "(" param_list ")" ] "{" { field_decl } "}"
              | "error" "{" { IDENT } "}"
              | "interface" IDENT [ "(" param_list ")" ] "{" { iface_item } "}" ;
  field_decl  = [ "pub" ] IDENT ":" type_expr ","? ;
  iface_item  = fn_signature | "type" IDENT ;
  ```
- **静态语义**：每个文件拥有独立顶层命名空间，同文件内重名报错、不同文件允许同名 `pub` 声明；`from`-import 只能出现在顶层且每行一条；`pub` 修饰声明仅对显式 import 了该文件的代码可见，经 `文件别名.<声明>` 访问；非 `pub` 仅定义文件可见。
- **动态语义**：无
- **ABI/降级**：顶层函数生成模块级 LLVM 函数；`pub` 不改变内部 klang ABI，`extern` 不生成隐藏 env 参数。
- **诊断**：
  - `duplicate top-level declaration '<name>'`：同模块顶层重名。
  - `expected function name`：顶层声明缺少名称。
- **验收**：
  - 正向：`e2e: run multi-file module with pub visibility`。
  - 负向：`sema rejects duplicate function`（顶层重名报 `duplicate function`）。
- **实现**：`src/parser.zig`、`src/sema.zig`
- **状态**：冻结

### R-SYN-002 语句与换行分隔

- **级别**：禁止
- **语法**：
  ```ebnf
  block       = "{" { newline } { stmt { newline } } "}" ;
  stmt        = decl_stmt | assign_stmt | expr_stmt | if_stmt | while_stmt
              | for_stmt | switch_stmt | return_stmt | break_stmt | continue_stmt
              | defer_stmt | block | unreachable_stmt ;
  unreachable_stmt = "unreachable" ;
  decl_stmt   = ( "const" | "var" ) ( IDENT | tuple_pattern ) [ ":" type_expr ] "=" expr ;
  ```
- **静态语义**：语句之间以换行分隔；`;` 在任何位置都是语法错误；表达式内二元或后缀运算符必须与左侧操作数位于同一行（括号、方括号、复合字面量内部除外）；`return` 可带表达式或裸 `return`，裸 `return` 仅在返回类型为 `struct {}` 的函数中合法。
- **动态语义**：语句按书写顺序执行；块内 `defer` 在块退出时执行。
- **ABI/降级**：无
- **诊断**：
  - `semicolons are not allowed in klang`：出现 `;`。
  - `missing return value in function returning '<T>'`：非空返回值函数使用裸 `return`。
- **验收**：
  - 正向：`parse hello world program`、`e2e: run functions recursion`。
  - 负向：`e2e: semicolon rejected`。
- **实现**：`src/parser.zig`
- **状态**：冻结

### R-SYN-003 类型语法

- **级别**：必须
- **语法**：
  ```ebnf
  type_expr     = "struct" "{" "}" | "bool" | INT_STR | FLOAT_STR | "usize" | "isize"
                | "[" INT "]" type_expr | "[" "]" [ "const" ] type_expr
                | "*" [ "const" ] type_expr
                | "(" type_expr { "," type_expr } ")"
                | "fn" "(" [ type_expr { "," type_expr } ] ")" [ type_expr ]
                | "error" "{" { IDENT } "}"
                | "enum" [ "(" INT_STR ")" ] "{" { IDENT [ "=" INT ] ","? } "}"
                | "union" [ "(" "enum" [ "(" INT_STR ")" ] ")" ] "{" { union_field ","? } "}"
                | IDENT [ "(" type_args ")" ] { "." IDENT }
                | "Self" [ "." IDENT ] ;
  union_field   = [ "pub" ] IDENT [ ":" type_expr ] ;
  int_str       = "i8" | "i16" | "i32" | "i64" | "i128"
                | "u8" | "u16" | "u32" | "u64" | "u128" ;
  float_str     = "f16" | "f32" | "f64" | "f128" ;
  ```
- **静态语义**：类型表达式在声明处与使用处按上下文解析；`[N]T` 的 `N` 必须为可编译期求值的非负整数；`[]T` 为可变切片、`[]const T` 为只读切片；类型实参与泛型参数个数、种类必须匹配。
- **动态语义**：无
- **ABI/降级**：类型布局见 §14（R-ABI-*）。
- **诊断**：
  - `expected type expression`：缺少类型表达式。
  - `unknown type '<name>'`：无法解析类型名。
  - `expected comptime integer array length`：数组长度不可编译期求值或为负。
- **验收**：
  - 正向：`e2e: build emits struct slice and result IR`、`e2e: println composites`。
  - 负向：`e2e: build errors for comptime evaluation`。
- **实现**：`src/parser.zig`、`src/sema.zig`
- **状态**：冻结

### R-EXPR-002 表达式与运算符

- **级别**：必须
- **语法**：
  ```ebnf
  expr        = logic_or ;
  logic_or    = logic_and { "||" logic_and } ;
  logic_and   = equality { "&&" equality } ;
  equality    = comparison { ( "==" | "!=" ) comparison } ;
  comparison  = bit_or { ( "<" | "<=" | ">" | ">=" ) bit_or } ;
  bit_or      = bit_xor { "|" bit_xor } ;
  bit_xor     = bit_and { "^" bit_and } ;
  bit_and     = shift { "&" shift } ;
  shift       = additive { ( "<<" | ">>" ) additive } ;
  additive    = multiplicative { ( "+" | "-" ) multiplicative } ;
  multiplicative = unary { ( "*" | "/" | "%" ) unary } ;
  unary       = ( "-" | "!" | "~" ) unary | "&" unary | "*" unary | postfix ;
  postfix     = primary { "(" args ")" | "." IDENT | "[" expr "]" | "[" expr? ".." expr? "]" } ;
  primary     = INT | FLOAT | STRING | "true" | "false" | IDENT
              | "(" expr ")" | "(" expr { "," expr } ")" | ".{" list? "}"
              | IDENT "{" list? "}" | "switch" "(" expr ")" "{" prongs "}" ;
  assign_op   = "=" | "+=" | "-=" | "*=" | "/=" | "%="
              | "&=" | "|=" | "^=" | "<<=" | ">>=" ;
  ```
- **静态语义**：运算符优先级与结合性按上面文法从左到右；词法按最长匹配识别 `<<=`、`>>=`、`<<`、`>>`、`&=`、`|=`、`^=`、`~` 等多字符运算符；`&&`、`||` 短路求值且两侧必须为 `bool`；比较运算符返回 `bool`；算术运算符两侧必须为同一数值类型（或字面量可被期望类型吸收），结果类型为操作数类型；位运算 `&`、`|`、`^` 与一元 `~` 仅适用于整数类型，二元运算两侧必须为同一整数类型（或整数字面量被期望类型吸收），结果类型与操作数类型相同；移位 `<<`、`>>` 左操作数必须为整数类型 `T`，右操作数必须为整数类型或整数字面量（字面量按左操作数类型吸收并检查范围），结果类型为 `T`；移位量按无符号值解释并在运行时检查 `0 <= n < bit_width(T)`，不满足时触发运行时失败；位运算符与移位运算符不适用于浮点、布尔或指针类型；一元 `&` 为取地址，二元 `&` 为按位与，按出现位置区分；`|` 在表达式中为按位或，在类型上下文中用于错误集并集，`switch` 载荷捕获写作 `pattern as name =>` 且不再使用 `|`；浮点与整数之间不做隐式算术转换；复合赋值 `&= |= ^= <<= >>=` 的类型与左值要求与 `= += -= *= /= %=` 相同，等价于 `lhs = lhs <op> rhs`（先读后写）。
- **动态语义**：整数除法向零截断，整数取余符号与被除数一致；整数加减乘、一元取负、除法与取余在执行时检查溢出与零除数（无符号结果超出 `[0, 2^N-1]` 或有符号结果超出表示范围均触发 panic；除零或取余零触发 panic；有符号最小整数除以或取余 `-1` 触发 panic），失败统一走 R-ERR-004 的 panic 路径并输出 `panic: integer overflow` 或 `panic: division by zero` 后 abort；`&`、`|`、`^`、`~` 按二进制补码位模式逐位运算，结果按 `T` 位宽截断；`<<` 左移丢弃高位并在低位补 0，结果按 `T` 位宽取模（不检查溢出）；`>>` 对有符号 `T` 执行算术右移（复制符号位），对无符号 `T` 执行逻辑右移（高位补 0）；移位量越界或为负时走 panic 路径输出 `panic: shift amount out of range` 并 abort；浮点运算遵循 IEEE 754（`f16`/`f32`/`f64`/`f128` 对应二进制 16/32/64/128 位）。
- **ABI/降级**：浮点算术直接映射 LLVM `fadd/fsub/fmul/fdiv/frem/fcmp/icmp`；整数加减乘降级为 `@llvm.sadd.with.overflow`/`@llvm.uadd.with.overflow`/`@llvm.ssub.with.overflow`/`@llvm.usub.with.overflow`/`@llvm.smul.with.overflow`/`@llvm.umul.with.overflow` 并检查溢出标志，一元整数取负检查有符号最小值或无符号非零，除法/取余前检查除数为零与有符号 `minInt / -1`，失败调用 `@klang.overflow_fail` 或 `@klang.div_zero_fail`；位运算降级为 LLVM `and`/`or`/`xor`，`~` 降级为与 `-1` 的 `xor`；`<<` 降级为 `shl`，`>>` 按符号降级为 `ashr`（有符号）或 `lshr`（无符号）；移位前插入移位量范围比较（`n < bit_width`）与失败路径调用（`@klang.shift_fail` 输出 `panic: shift amount out of range` 并 abort）；复合赋值降级为加载、位运算/移位与存储；短路逻辑以基本块控制流降级。
- **诊断**：
  - `operator '<op>' requires numeric operands`：算术操作数类型非数值。
  - `comparison requires operands of the same type`：比较两侧类型不一致。
  - `operator '<op>' requires integer operands`：位运算/移位操作数非整数（浮点/布尔/指针）。
  - `bitwise operands must have the same integer type`：`& | ^` 两侧整数类型不一致。
  - `shift amount out of range`：编译期移位量为负或 ≥ 位宽；运行时输出 `panic: shift amount out of range` 并 abort。
  - `cannot assign to immutable variable '<name>'`：复合赋值左值不可变。
- **验收**：
  - 正向：`e2e: run bitwise and shift operators with compound assignments`、`e2e: runtime panic on overflow division and bounds`。
  - 负向：`e2e: reject bitwise shift on float bool and out of range shift`。
- **实现**：`src/lexer.zig`、`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

## 2. 类型系统

### R-TYPE-001 基础类型与数值语义

- **级别**：必须
- **语法**：见 R-SYN-003 的 `int_str`、`float_str`、`"bool"`、`"usize"`、`"isize"`。
- **静态语义**：基础类型为有符号整数 `i8/i16/i32/i64/i128`、无符号整数 `u8/u16/u32/u64/u128`、浮点 `f16/f32/f64/f128`、布尔 `bool`；`usize` 固定为 `u64`，`isize` 固定为 `i64`（所有目标平台一致）；`void` 不是类型名，也不是值标识符，使用 `void` 报未定义名称错误。
- **动态语义**：整数按位宽精确运算；`bool` 仅 `true`/`false`；浮点遵循 IEEE 754 二进制 16/32/64/128 格式。
- **ABI/降级**：`iN`/`uN` 降级为 LLVM `iN`；`f16/f32/f64/f128` 降级为 `half/float/double/fp128`；`bool` 逻辑值为 `i1`，内存存储占 1 字节、对齐 1；指针宽度由目标平台决定，切片长度为 `i64`。
- **诊断**：
  - `undefined type 'void'`：类型位置使用 `void`。
  - `undefined identifier 'void'`：值位置使用 `void`。
- **验收**：
  - 正向：`e2e: run empty struct value and reject void and undefined misuse`（既有断言）。
  - 负向：`sema accepts empty struct value and rejects void type and value`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-TYPE-002 空结构体

- **级别**：必须
- **语法**：
  ```ebnf
  empty_struct_type    = "struct" "{" "}" ;
  empty_struct_literal = ".{" "}" ;
  ```
- **静态语义**：`struct {}` 是空结构体类型，其唯一值写作 `.{}`，字面量不得携带字段；`struct {}` 允许作为变量类型、函数返回值、`Result` 的 ok 载荷（`Result(struct {}, E)`）以及接口方法返回值；禁止作为命名结构体字段、函数参数、数组/切片/指针/元组元素、`enum`/`union` 字段、`Optional` 载荷、泛型实参或容器元素类型；`const x: struct {} = undefined` 合法，但读取前必须初始化。
- **动态语义**：空结构体值不携带数据，复制与比较无运行时开销；`std.io.println` 打印空结构体值输出 `struct {}`。
- **ABI/降级**：`struct {}` 降级为 LLVM 空结构体 `{}`，大小 0、对齐 1；在 `Result`/`Optional` 中作为载荷位置时使用 `i8` 占位（不携带数据）。
- **诊断**：
  - `empty struct is not allowed as '<position>'`：空结构体出现在禁止位置。
  - `empty struct literal cannot have fields`：`.{}` 携带字段。
- **验收**：
  - 正向：`e2e: run empty struct value and reject void and undefined misuse`（既有断言）。
  - 负向：`e2e: run empty struct value and reject void and undefined misuse`。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-TYPE-003 命名结构体

- **级别**：必须
- **语法**：
  ```ebnf
  struct_decl   = "struct" [ "(" param_list ")" ] "{" { field_decl } "}" ;
  struct_lit    = IDENT [ "(" type_args ")" ] "{" [ field_init { "," field_init } ] "}" ;
  field_init    = IDENT ":" expr | "." IDENT "=" expr ;
  ```
- **静态语义**：字段按声明顺序排列，每个字段必须显式写类型；结构体字面量字段顺序任意，但必须完整且不得重复；结构体为值语义（赋值、传参、返回按值复制）；递归结构体必须通过指针或切片间接；`pub` 字段可跨文件/跨包访问，非 `pub` 字段仅定义文件可读写与字面量初始化。
- **动态语义**：结构体复制按字段浅拷贝；嵌套字段读写作用于同一存储位置；接口值、指针等字段按值复制引用本身。
- **ABI/降级**：命名结构体布局见 R-ABI-002；字段顺序不重排。
- **诊断**：
  - `missing field '<name>' in struct literal`：字面量缺字段。
  - `duplicate field '<name>' in struct literal`：字面量重复字段。
  - `field '<name>' of struct '<S>' is private`：跨文件访问非 `pub` 字段。
  - `recursive struct '<S>' must be indirected through pointer or slice`：非法递归结构体。
- **验收**：
  - 正向：`e2e: run struct fields methods and value semantics`。
  - 负向：`e2e: build errors for milestone 3 semantics`。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-TYPE-004 数组与切片

- **级别**：必须
- **语法**：
  ```ebnf
  array_type   = "[" INT "]" type_expr ;
  slice_type   = "[" "]" [ "const" ] type_expr ;
  index_expr   = expr "[" expr "]" ;
  slice_expr   = expr "[" [ expr ] ".." [ expr ] "]" ;
  ```
- **静态语义**：`[N]T` 为长度 `N` 的固定数组，`N` 必须是编译期非负整数；`[]T` 为可变切片，`[]const T` 为只读切片；数组支持 `.len`、索引、切片；切片支持 `.len`、索引、切片；数组初始化用 `.{ ... }` 且元素数必须等于 `N`；切片索引与切片边界在运行时检查，越界或逆序失败；`[N]T` 可退化为 `[]T`/`[]const T`，`[]T` 可退化为 `[]const T`；`[N]u8`、`[]const u8` 与字符串字面量在需要 `[]const u8` 的上下文中互通。
- **动态语义**：数组按元素连续存储；切片值是 `{ptr, len}` 视图，不拥有元素内存；索引 `a[i]` 读取或写入第 `i` 个元素；切片 `a[s..e]` 生成 `[s, e)` 视图；越界或逆序走 panic 路径，向 stderr 输出 `panic: index out of bounds` 并 abort。
- **ABI/降级**：`[N]T` 降级为 `[N x T]`；切片降级为 `{ptr, i64}`；越界检查以无符号比较与 `@klang.bounds_fail` 调用降级。
- **诊断**：
  - `array length must be comptime`：数组长度不是编译期常量。
  - `array literal has <m> elements, expected <n>`：数组字面量元素数不匹配。
  - `cannot assign to immutable slice element`：写入 `[]const T` 元素。
- **验收**：
  - 正向：`e2e: run arrays slices indexing and slicing`、`e2e: runtime array and slice bounds checks`。
  - 负向：`e2e: runtime array and slice bounds checks`（断言 `panic: index out of bounds`）。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-TYPE-005 指针

- **级别**：必须
- **语法**：
  ```ebnf
  pointer_type = "*" [ "const" ] type_expr ;
  addr_expr    = "&" unary ;
  deref_expr   = "*" unary ;
  ```
- **静态语义**：`&lvalue` 取地址得到 `*T`，对不可变左值得到 `*const T`；`*p` 解引用，读要求 `*T` 或 `*const T`，写要求 `*T` 且被指向存储可变；`*T` 可隐式转换为 `*const T`；指针到结构体支持 `.field` 自动解引用，指针到数组/切片/字符串支持索引/切片/`.len`/`for`；不允许对临时值取地址。
- **动态语义**：指针持有目标存储地址；解引用读取或写入当前值；悬垂指针解引用行为未定义。
- **ABI/降级**：所有指针降级为 LLVM `ptr`；空指针值为 `null`；取地址与解引用直接映射 LLVM 指针操作。
- **诊断**：
  - `cannot take address of temporary value`：对非左值取地址。
  - `cannot assign through pointer to const`：通过 `*const T` 写入。
- **验收**：
  - 正向：`e2e: run pointers and auto deref fields`。
  - 负向：`sema rejects write through const pointer`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-TYPE-006 元组与解构

- **级别**：必须
- **语法**：
  ```ebnf
  tuple_type      = "(" type_expr { "," type_expr } ")" ;
  tuple_literal   = "(" expr { "," expr } ")" | ".{" expr { "," expr } "}" ;
  tuple_field     = "." INT { "." INT } ;
  tuple_pattern   = "(" pattern { "," pattern } ")" ;
  pattern         = IDENT | "_" | tuple_pattern ;
  destructure_decl = ( "const" | "var" ) tuple_pattern ":" type_expr "=" expr ;
  destructure_assign = tuple_pattern "=" expr ;
  ```
- **静态语义**：元组元素不得为 `struct {}`；数字字段从 `.0` 开始按位置访问，支持链式 `.0.1`；声明位置元组解构必须带显式类型注解 `: (T1, T2, ...)`；赋值位置解构与解构后的写回要求左侧均为可变左值；函数参数位置元组解构的每个元素参数必须写类型；模式中的 `_` 表示丢弃对应元素。
- **动态语义**：元组字面量先求值所有元素；赋值位置元组解构先整体求值右侧再逐元素写回；嵌套解构按深度优先顺序绑定。
- **ABI/降级**：元组布局等价于字段名为 `0..n-1` 的结构体，按声明顺序自然对齐（见 R-ABI-002）。
- **诊断**：
  - `tuple destructuring requires an explicit type annotation`：声明位置解构缺类型注解。
  - `tuple element count mismatch`：解构模式与右侧元组长度不一致。
  - `cannot assign to non-lvalue tuple element`：解构赋值目标不是可变左值。
- **验收**：
  - 正向：`e2e: tuple destructuring and chained field access`。
  - 负向：`e2e: declarations and for bindings require explicit types`（既有断言 `tuple destructuring requires an explicit type annotation`）。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-TYPE-007 函数类型与函数值

- **级别**：必须
- **语法**：
  ```ebnf
  fn_type      = "fn" "(" [ type_expr { "," type_expr } ] ")" [ type_expr ] ;
  fn_literal   = "fn" "(" param_list ")" [ type_expr ] block ;
  ```
- **静态语义**：函数类型 `fn(T1, T2) R` 表示接收 `T1, T2` 并返回 `R` 的函数值；具名非方法函数名与非捕获/捕获函数字面量均可作为函数值；函数值可赋值、传参、返回并通过变量或参数调用；函数字面量按引用捕获外层局部变量，捕获的不可变变量赋值报错，捕获的可变变量赋值写回外层变量；`const f = fn(...) { ... f(...) ... }` 支持匿名函数自递归；泛型函数值必须显式写类型实参 `f(T)` 且要求函数有运行时参数。
- **动态语义**：函数值调用等价于以保存的 `env` 与实参调用代码指针；捕获变量位于堆单元，逃逸函数值在调用间共享该单元；非捕获函数值 `env` 为空指针。
- **ABI/降级**：函数值布局 `{ptr code, ptr env}`（`%klang.fn`）；所有内部 klang 函数带隐藏首参 `ptr %env`，直接调用传 `null`；捕获函数体从 `env` 指向的变量单元指针数组读取/写回捕获变量。
- **诊断**：
  - `cannot assign to captured constant`：对捕获的不可变变量赋值。
  - `function value type mismatch`：函数值与目标函数类型参数/返回不一致。
- **验收**：
  - 正向：`e2e: closures by reference and mutable capture`（既有断言）。
  - 负向：`sema rejects assigning to captured outer local`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-TYPE-008 字符串与隐式转换白名单

- **级别**：必须
- **语法**：无
- **静态语义**：字符串字面量类型为 `[]const u8`；`str` 是预声明的 `[]const u8` 别名类型，可用于类型标注，与 `[]const u8` 互通且诊断/显示为 `[]const u8`；内部表示与切片一致为 `{ptr, i64}`；除以下白名单外禁止任何隐式类型转换：（1）`[N]T` → `[]T` / `[]const T`；（2）`[]T` → `[]const T`；（3）`*T` → `*const T`；（4）错误集 `E1` → `E2` 当 `E1` 的标签集合是 `E2` 的子集；（5）整数字面量/浮点字面量吸收到期望数值类型；（6）字符串字面量 → `[]const u8`。
- **动态语义**：隐式转换不产生运行时检查（数组/切片退化仅构造 `{ptr, len}` 视图）；错误集扩展仅改变静态类型，运行时错误标签 ID 不变。
- **ABI/降级**：转换按白名单生成为零成本视图构造、指针位转换或类型拓宽；窄错误集到宽错误集不改变值表示。
- **诊断**：
  - `expected type '<T>', found '<U>'`：不在白名单中的类型不匹配。
  - `cannot assign '<U>' to '<T>'`：赋值方向不在白名单。
- **验收**：
  - 正向：`e2e: run implicit array decay`、`e2e: run error sets result optional propagation`。
  - 负向：`sema rejects mixed float and integer operands`。
- **实现**：`src/sema.zig`
- **状态**：冻结

### R-EXPR-001 字面量期望类型

- **级别**：必须
- **语法**：无
- **静态语义**：整数与浮点字面量必须能由上下文确定为具体数值类型；有期望类型时按期望类型检查范围；无期望类型的整数字面量默认 `i64`，无期望类型的浮点字面量默认 `f64`；字符串字面量始终为 `[]const u8`；`bool` 字面量始终为 `bool`；`null` 不是字面量关键字，空指针通过指针上下文构造。
- **动态语义**：字面量在运行时按最终类型求值。
- **ABI/降级**：无
- **诊断**：
  - `integer literal <n> is out of range for type '<T>'`：整数字面量越界。
  - `float literal is out of range for type '<T>'`：浮点字面量无法表示。
- **验收**：
  - 正向：`e2e: run arithmetic and println`、`e2e: run float arithmetic comparisons and println`。
  - 负向：`sema rejects out of range literal`。
- **实现**：`src/sema.zig`
- **状态**：冻结

## 3. 声明、作用域与初始化

### R-DECL-001 值绑定必须显式写类型

- **级别**：禁止
- **语法**：
  ```ebnf
  value_decl = ( "var" | "const" ) IDENT ":" type_expr "=" expr ;
  ```
- **静态语义**：所有值绑定必须显式写 `: T`；省略类型由编译器报错；不做任何类型推断；`var` 可变，`const` 不可变；`const` 值不可重新赋值；值的类型与初始化表达式必须匹配（允许 R-TYPE-008 白名单转换）。
- **动态语义**：声明语句创建变量并在当前作用域绑定到初始化值；`var` 后续可通过赋值改变值。
- **ABI/降级**：局部变量降级为 LLVM `alloca` 或 SSA 值（优化后）；`const` 不改变运行时可变性要求，只影响静态检查。
- **诊断**：
  - `variable declaration '<name>' requires an explicit type annotation`：值绑定省略类型。
  - `cannot assign to immutable variable '<name>'`：向 `const` 赋值。
- **验收**：
  - 正向：`e2e: declarations and for bindings require explicit types`、`e2e: reassignment is allowed but inner redeclaration rejected`。
  - 负向：`e2e: declarations and for bindings require explicit types`（既有断言）。
- **实现**：`src/parser.zig`、`src/sema.zig`
- **状态**：冻结

### R-DECL-002 类型声明

- **级别**：必须
- **语法**：
  ```ebnf
  type_binding = "const" IDENT "=" type_decl ;
  ```
- **静态语义**：顶层 `const Name = struct/error/interface/...` 是类型声明，不使用 `: type` 标注；类型声明不产生运行时值；重名类型声明报错；类型声明可被 `pub` 修饰。
- **动态语义**：无
- **ABI/降级**：类型声明不产生运行时存储；命名结构体与接口按对应 ABI 规则生成类型定义。
- **诊断**：
  - `expected type declaration after '='`：`const Name =` 后不是受支持的类型声明。
  - `duplicate type declaration '<name>'`：同名类型重复声明。
- **验收**：
  - 正向：`e2e: run interfaces vtable and dynamic dispatch`、`e2e: run error sets result optional propagation`。
  - 负向：`e2e: declarations and for bindings require explicit types`。
- **实现**：`src/parser.zig`、`src/sema.zig`
- **状态**：冻结

### R-DECL-003 可见性与 `pub`

- **级别**：必须
- **语法**：`[ "pub" ]` 可修饰顶层 `fn`、`const` 类型声明、`interface`、结构体 `extern` 声明、结构体字段与静态方法。
- **静态语义**：同模块与跨模块一致：文件必须显式 `from <模块> import <文件> as <文件别名>` 才能访问目标文件的 `pub` 声明，并经 `文件别名.<声明>` 访问；非 `pub` 顶层声明仅在定义文件内可见，import 也看不到；非 `pub` 字段/方法在定义文件外访问报错；不同文件允许同名 `pub` 声明，同一文件内重名报错；文件别名不能重复、不能与同模块任一 `pub` 顶层声明同名、不能是关键字或 `self`。
- **动态语义**：无
- **ABI/降级**：`pub` 不改变 ABI；`extern` 声明按 C ABI 导出/导入，见 R-ABI-004。
- **诊断**：
  - `function '<name>' is private to its file` / `type '<name>' is private to its file`：访问导入文件非 `pub` 声明。
  - `field '<name>' of struct '<S>' is private to its file`：访问非 `pub` 字段。
  - `import alias '<alias>' is already used`：文件别名重复。
  - `import alias '<alias>' conflicts with pub declaration in <file>`：文件别名与同模块 `pub` 声明同名。
- **验收**：
  - 正向：`e2e: same-module explicit from-import and alias constraints`。
  - 负向：`e2e: build errors for subpackage private declarations`。
- **实现**：`src/sema.zig`、`src/packages.zig`
- **状态**：冻结

### R-DECL-004 作用域、重新赋值与禁止遮蔽

- **级别**：禁止
- **语法**：无
- **静态语义**：块、`if`/`else`、`while`、`for` 循环体、`switch` 捕获分支、闭包体均引入内部作用域；函数参数、`for` 元素/索引绑定、`switch` 捕获变量、闭包参数均视为该作用域内的变量声明；同一作用域内重复声明同名变量报 `redefinition of '<name>'`；内部作用域禁止声明与任何外部作用域同名的变量，报 `redeclaration of '<name>' in inner scope is not allowed`；对已声明 `var` 的重新赋值（含在内部作用域对外层可访问变量赋值）合法；兄弟作用域可各自声明同名变量；以 `__klang` 开头的内部合成临时变量不参与遮蔽检查。
- **动态语义**：重新赋值按作用域查找最近绑定并写回其存储；内部作用域同名变量在规范上不存在。
- **ABI/降级**：无
- **诊断**：
  - `redefinition of '<name>'`：同一作用域重复声明。
  - `redeclaration of '<name>' in inner scope is not allowed`：内部作用域遮蔽外部变量。
- **验收**：
  - 正向：`e2e: reassignment is allowed but inner redeclaration rejected`（既有断言）。
  - 负向：`sema rejects shadowing outer variables while allowing reassignment`（既有单元测试）。
- **实现**：`src/sema.zig`
- **状态**：冻结

### R-DECL-005 `undefined` 与路径敏感初始化

- **级别**：禁止
- **语法**：
  ```ebnf
  undef_decl = "var" IDENT ":" type_expr "=" "undefined" ;
  ```
- **静态语义**：`undefined` 仅允许出现在 `var name: T = undefined` 的初始化位置；`const`、赋值右值、函数参数/返回值、结构体/数组/元组字段及嵌套表达式中的 `undefined` 均报错；抽象类型注解（`Task`、`Result(Task, ...)`、迭代器等）不允许 `undefined`；读取未初始化变量报 `use of uninitialized variable '<name>'`；初始化采用路径敏感检查：整体赋值、字段/索引赋值（如 `s.field = ...`、`buf[0] = 65`）或对变量取地址 `&x` 视为已初始化；复合赋值 `+=` 等先读后写，未初始化时按非法读取处理；`if`/`else` 所有继续执行路径完成初始化后才视为已初始化；`switch` 各继续分支按合并规则处理；循环体中的赋值在循环后保留初始化状态；变量一旦被赋值为 `undefined` 之后的读取行为等同未初始化。
- **动态语义**：未初始化存储内容未定义，但规范禁止任何可能读取它的路径通过编译；`var ... = undefined` 生成未初始化栈/寄存器值。
- **ABI/降级**：`undefined` 降级为 LLVM `undef`；初始化分析仅存在于前端语义检查。
- **诊断**：
  - `'undefined' is only allowed as uninitialized placeholder of a 'var' declaration`：`undefined` 出现在禁止位置。
  - `use of uninitialized variable '<name>'`：读取未初始化变量。
- **验收**：
  - 正向：`sema enforces definite initialization for undefined variables`、`e2e: reading uninitialized variable is rejected`。
  - 负向：`sema rejects undefined outside var uninitialized placeholder`（既有单元测试）。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-DECL-006 静态结构体方法与 comptime 静态方法

- **级别**：必须
- **语法**：
  ```ebnf
  static_method = [ "pub" ] "fn" IDENT "." IDENT "(" param_list ")" [ "where_clause" ] [ type_expr ] block ;
  comptime_static_method = [ "pub" ] "comptime" "fn" IDENT "." IDENT "(" param_list ")" [ type_expr ] block ;
  ```
- **静态语义**：`fn Type.name(...)` 声明静态方法，以 `Type.name(args...)` 或跨文件 `alias.Type.name(args...)` 调用；类型可为当前文件或其他（同模块/跨模块）文件的类型或泛型结构体名；跨文件调用要求方法 `pub` 且类型已显式 import；静态方法可带 `comptime` 参数成为泛型静态方法，支持显式类型实参与类型推断；泛型结构体静态方法必须带 `comptime` 参数；`comptime fn Type.name(...)` 只能在 comptime 上下文调用，运行期调用报错；未知静态方法报错。
- **动态语义**：普通静态方法按普通函数调用；comptime 静态方法在语义分析阶段求值，不生成运行时函数。
- **ABI/降级**：普通静态方法符号为 `Type.name` 对应的内部函数符号，带隐藏 `ptr %env`；comptime 静态方法不生成 IR。
- **诊断**：
  - `unknown static method '<T>.<m>'`：未知静态方法。
  - `generic struct static method must have a comptime parameter`：泛型结构体静态方法缺 comptime 参数。
  - `comptime function cannot be called at runtime`：运行期调用 comptime 函数。
- **验收**：
  - 正向：`e2e: generic inference static methods and nested Self dispatch`（既有断言）。
  - 负向：`e2e: generic inference static methods and nested Self dispatch`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

## 4. 控制流

### R-CTRL-004 `if` 只能作语句

- **级别**：必须
- **语法**：
  ```ebnf
  if_stmt = "if" "(" expr ")" block [ "else" ( if_stmt | block ) ] ;
  block   = "{" { stmt } "}" ;
  ```
- **静态语义**：`if` 是语句，不是表达式；条件表达式必须是 `bool`；两个分支必须是块，`else if` 是 `else` 后接另一个 `if` 语句的语法糖；禁止把 `if` 用在任何需要值的位置：变量初始化右值、赋值右值、函数实参、`return` 表达式、二元/一元运算操作数、数组/结构体/元组字面量元素、函数返回值等均报 `if is a statement and cannot be used as an expression`；`if` 分支不产生值，也不要求两个分支类型一致；分支内对变量的赋值按普通块语句处理，`undefined` 初始化检查按 R-DECL-005 的路径规则执行；需要按条件得到值时，使用在分支中给显式类型变量赋值，或使用 `switch` 表达式。
- **动态语义**：先求值条件，为 `true` 执行 `then` 块，否则执行 `else` 块（没有 `else` 则跳过）；分支块引入独立作用域；离开分支时执行其中的 `defer`。
- **ABI/降级**：按 LLVM 基本块条件分支（`cond` + 两个后继块，可选合并块）降级；不生成值合并 phi，除非分支内赋值经普通变量 SSA 化产生。
- **诊断**：
  - `if condition must be bool`：条件类型不是 `bool`。
  - `if is a statement and cannot be used as an expression`：把 `if` 放进表达式位置。
  - `expected block after if condition`：条件后缺失 `{ ... }` 分支体。
- **验收**：
  - 正向：`e2e: if else and else if statements`。
  - 负向：`e2e: reject if expression in value position`。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-CTRL-005 `unreachable` 不可达断言

- **级别**：必须
- **语法**：
  ```ebnf
  unreachable_stmt = "unreachable" ;
  unreachable_prong = "unreachable" ;
  ```
- **静态语义**：`unreachable` 是语言内建关键字，只能写作独立语句（`unreachable` 单独一行）或 `switch` 分支体（`pattern => unreachable`）；不得作为变量名、类型名或表达式参与赋值、运算与函数实参；`unreachable` 是发散语句，所在块在它之后视为已终止（满足非 `struct {}` 函数的返回路径检查），后续语句不再要求可达；`switch` 分支体为 `unreachable` 时该分支不参与结果类型合并；`unreachable` 不进入 comptime 求值，在 comptime 上下文使用报错。
- **动态语义**：执行到 `unreachable` 时立即走 panic 路径，向 stderr 输出 `panic: reached unreachable` 并调用 `abort()` 以非零状态终止进程；终止前不执行 `defer`、不返回调用方、不执行后续语句。
- **ABI/降级**：降级为调用 `@klang.panic(ptr @.unreachable.msg, i64 19)` 后紧跟 LLVM `unreachable` 终结指令；`@.unreachable.msg` 为私有常量字节串 `"reached unreachable"`。
- **诊断**：
  - 运行期：`panic: reached unreachable` 输出到 stderr 并 abort。
  - `expected variable name`：把保留字 `unreachable` 用作标识符。
  - `unreachable is not allowed in comptime context`：在 comptime 表达式或 comptime 函数中使用 `unreachable`。
- **验收**：
  - 正向：`e2e: unreachable panics at runtime`、`e2e: fmt formats unreachable and assert calls`。
  - 负向：`e2e: reject invalid assert calls`（`unreachable` 作标识符被拒）。
- **实现**：`src/lexer.zig`、`src/ast.zig`、`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-CTRL-001 `while`、`break` 与 `continue`

- **级别**：必须
- **语法**：
  ```ebnf
  while_stmt = "while" "(" expr ")" block ;
  break_stmt = "break" ;
  continue_stmt = "continue" ;
  ```
- **静态语义**：`while` 条件表达式必须为 `bool`；循环体为块；`break`/`continue` 只能出现在循环体内（含嵌套 `switch` 位于循环内时 `break` 仍作用于最近循环；`switch` 分支不使用 `break` 语句退出）；`break`/`continue` 路径执行经过的 `defer` 清理。
- **动态语义**：每次迭代先求值条件，为 `true` 执行循环体，为 `false` 退出；`continue` 跳到下一次条件检查；`break` 退出当前循环；循环合并时保留循环体内已完成的初始化状态。
- **ABI/降级**：降级为 LLVM 基本块与条件分支；`defer` 清理块在跳转前插入。
- **诊断**：
  - `'break' outside loop`：非循环内使用 `break`。
  - `'continue' outside loop`：非循环内使用 `continue`。
  - `while condition must be bool`：条件类型非 `bool`。
- **验收**：
  - 正向：`e2e: run while loop sum`、`e2e: run defer with switch return and loop break`。
  - 负向：`sema rejects break outside loop`。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-CTRL-002 `for` 与内建迭代源

- **级别**：必须
- **语法**：
  ```ebnf
  for_stmt = "for" iter_source "as" IDENT ":" type_expr [ "," IDENT ":" type_expr ] block ;
  iter_source = expr | expr ".." expr ;
  ```
- **静态语义**：`for` 是内建控制流语句，仅支持内建迭代源：数组 `[N]T`、切片 `[]T`/`[]const T`、字符串/字节切片 `[]const u8`/`str`、整数范围 `a..b`（左闭右开，`a`、`b` 必须为同一整数类型）；`for` 不定义也不识别任何迭代协议、接口或源到源展开规则：不调用 `iterate()`/`next()`，不识别用户自定义类型、`interface` 值、`std.iter.Iterator(T)` 或任何标准库组合子结果；对非内建源使用 `for` 报 `type '<T>' is not a builtin iterable`；绑定必须显式写元素类型，索引绑定（若写）必须写 `usize`；禁止 `_`；单绑定为 `item: T`，双绑定为 `item: T, idx: usize`；没有隐式 `.iter()` 或隐式数组索引；索引绑定由编译器独立计数，从 0 开始递增。
- **动态语义**：对源表达式求值一次；数组/切片/字符串按长度 `len` 逐索引遍历，第 `i` 次迭代绑定 `source[i]` 与（若有）索引 `i`（`i = 0, 1, ..., len-1`）；整数范围从 `a` 递增到 `b - 1`（每步 +1；`a >= b` 时零次迭代）；`break`/`continue` 与 `defer` 按 R-CTRL-001/R-CTRL-003 执行；自定义迭代必须改用 `while` 显式循环消费元素（例如索引循环或 R-STD-006 的标准库迭代器 `next()`）。
- **ABI/降级**：数组/切片/字符串降级为长度与索引 `i64` 的索引循环，按元素类型 GEP/加载/存储；整数范围降级为当前值与终值的比较递增循环；不生成任何 `iterate`/`next`、vtable 或方法调用。
- **诊断**：
  - `type '<T>' is not a builtin iterable`：`for` 源不是数组/切片/字符串/整数范围（包括用户类型、接口值与 `std.iter.Iterator(T)`）。
  - `for item binding '<name>' requires an explicit type`：元素绑定缺类型或写 `_`。
  - `for index binding '<name>' requires an explicit type`：索引绑定缺类型或写 `_`。
  - `range bounds must have the same integer type`：范围两端类型不同或非整数。
- **验收**：
  - 正向：`e2e: for over array slice string and integer range`。
  - 负向：`e2e: reject for over custom type interface and std.iter iterator`。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-CTRL-003 `defer`

- **级别**：必须
- **语法**：
  ```ebnf
  defer_stmt = "defer" expr ;
  ```
- **静态语义**：`defer` 作用于其所在块作用域；同一作用域多个 `defer` 按声明逆序执行；`return`、`break`、`continue`、到达块末尾以及错误路径退出均先执行所有尚未执行的 `defer`；错误路径清理必须显式写在 `err` 分支；不存在 `errdefer`。
- **动态语义**：`defer` 在控制流离开作用域时执行一次；若 `defer` 语句在声明后已被执行到，则在退出时执行；块内每次循环迭代的 `defer` 在该次迭代作用域退出时执行。
- **ABI/降级**：降级为在每个基本块终结指令（`ret`/跳转）之前插入对应 cleanup 基本块；嵌套作用域按逆序链式清理；无 `errdefer` 特殊降级。
- **诊断**：
  - `defer requires an expression`：缺少表达式。
  - `unknown keyword 'errdefer'`：使用不存在的 `errdefer`。
- **验收**：
  - 正向：`e2e: run defer order on return`、`e2e: run defer with switch return and loop break`、`e2e: run defer in nested block and while`。
  - 负向：`e2e: reject unsupported language constructs`（`errdefer` 被拒绝）。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-SWITCH-001 `switch`

- **级别**：必须
- **语法**：
  ```ebnf
  switch_expr = "switch" "(" expr ")" "{" prong { "," prong } ","? "}" ;
  prong       = ( INT [ "..." INT ] | "." IDENT | "else" )
                [ "as" IDENT ] "=>" ( expr | block | "return" [ expr ] | "unreachable" ) ;
  ```
- **静态语义**：整数 `switch` 支持字面量分支与闭区间 `a...b`，必须有 `else`；错误集/`Result`/`Optional`/`enum`/`union(enum)` 的标签分支必须穷尽或写 `else`；`switch` 只允许用于整数、错误集、`Result`、`Optional`、`enum` 与 `union(enum)`，对普通结构体、`struct {}`、无标签 `union` 使用报错；重复或重叠分支报错；`pattern as name => body` 捕获 payload 并绑定为该标签载荷类型（`as _` 表示忽略载荷且不绑定名字），只能用于带载荷的 `Result`/`Optional`/`union(enum)` 分支，无载荷标签捕获报 `cannot capture payload of unit variant`；已移除 `=> |name|` 捕获写法，出现时解析报 `switch payload capture uses 'as name =>' syntax, not '|name|'`；`enum` 分支标签可写 `.field` 或 `EnumName.field`，`union(enum)` 分支标签可写 `.field` 或 `UnionName.field`；分支体可为表达式、块或 `return`；`switch` 可作表达式与语句，作表达式时所有非 `return` 分支类型一致；`switch` 标签分支匹配错误标签值、`enum` 标签值、`Result` 的 `ok`/`err`、`Optional` 的 `some`/`none`、`union(enum)` 的变体标签。
- **动态语义**：按书写顺序求值分支条件并匹配第一个命中分支；整数范围匹配包含两端；`Result`/`Optional` 标签匹配读取第一个 `i8` tag 字段（`Result` tag `0=ok, 1=err`；`Optional` tag `0=none, 1=some`）；`enum` 匹配比较其底层整数标签；`union(enum)` 匹配比较偏移 0 的标签字段并仅在命中带载荷变体时读取载荷区；无匹配且无 `else` 为未定义，但穷尽检查禁止其通过编译。
- **ABI/降级**：整数分支降级为条件比较链；`enum` 分支降级为其底层整数标签比较；`union(enum)` 分支降级为读取 tag 字段并做值比较，命中载荷变体时从 payload 区偏移提取；`Result`/`Optional` 标签分支按 R-ABI-003 读取 tag 与载荷。
- **诊断**：
  - `switch on integer requires else branch`：整数分支缺少 `else`。
  - `duplicate switch case`：重复分支。
  - `non-exhaustive switch`：标签分支不穷尽（含 `enum` 与 `union(enum)`）。
  - `cannot switch on untagged union`：对无标签 `union` 使用 `switch`。
  - `cannot capture payload of unit variant`：对无载荷标签使用 `as name` 捕获。
  - `switch payload capture uses 'as name =>' syntax, not '|name|'`：使用已移除的 `=> |name|` 捕获语法。
  - `expected capture name after 'as'`：`as` 后缺少捕获绑定名。
- **验收**：
  - 正向：`e2e: switch payload capture uses as binding`、`e2e: run switch integers ranges and expression`、`e2e: error set and union(enum) share tagged switch mechanics`。
  - 负向：`e2e: switch payload capture uses as binding`（旧 `=> |name|` 报错）、`sema rejects non-exhaustive switch`。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-TYPE-009 `enum` 枚举

- **级别**：必须
- **语法**：
  ```ebnf
  enum_decl   = "enum" [ "(" int_str ")" ] "{" enum_field { "," enum_field } ","? "}" ;
  enum_field  = IDENT [ "=" INT ] ;
  enum_value  = IDENT "." IDENT | "." IDENT ;
  ```
- **静态语义**：`enum` 声明具名枚举类型，至少有一个字段且字段名唯一；可选底层整数类型 `(int_str)`，缺省为 `u32`，底层类型必须是内置整数类型（`i8..i128`、`u8..u128`、`usize`、`isize`）；字段可写显式整数字面量值，省略时首字段为 `0`、后续为前一字段值 + 1；所有字段值必须是编译期整数、落在底层整数类型范围内且互不相同，否则报错；枚举值构造写作 `Color.red`，在期望枚举类型的上下文中也允许 `.red` 简写（`.field` 的期望类型为错误集时表示错误标签，为 `enum`/`union(enum)` 时表示对应标签值）；枚举类型与整数类型、不同枚举类型之间不允许隐式转换；同类型枚举支持 `==`/`!=` 返回 `bool`，不支持大小比较；`switch` 枚举必须穷尽或写 `else`；枚举可作为变量、参数、返回值、结构体/联合字段、数组/切片/元组/指针/接口/泛型实参类型，可在其上定义方法；提供内建显式转换：`v.toInt() BackingInt` 返回底层整数值，`EnumName.fromInt(x) Result(EnumName, CastError)` 在 `x` 不是任何已声明字段值时返回 `.err = .Overflow`；`EnumName.toInt(v)` 与 `EnumName.fromInt(x)` 亦可按普通调用书写。
- **动态语义**：枚举值在运行时就是底层整数标签；`==`/`!=` 比较标签值；`toInt()` 返回标签；`fromInt(x)` 按声明字段值查找并返回 `.ok` 或 `.err = .Overflow`；`switch` 按标签匹配；打印输出 `EnumName.field` 形式。
- **ABI/降级**：枚举值布局等于底层整数类型（默认 `u32`，大小 4、对齐 4；显式底层类型按其大小/对齐）；降级为 LLVM `iN`；枚举字面量降级为对应整型常量；`toInt` 为位级无操作转换；`fromInt` 降级为标签值比较链并返回 `Result(EnumName, CastError)`；枚举值不生成运行时类型元数据。
- **诊断**：
  - `enum backing type must be an integer type`：底层类型非整数。
  - `enum must have at least one field`：空枚举。
  - `duplicate enum field '<name>'`：字段重名。
  - `duplicate enum value <n> for field '<name>'`：标签值重复。
  - `enum value <n> is out of range for type '<T>'`：标签值超出底层类型范围。
  - `enum '<E>' has no field '<f>'`：访问不存在的字段。
  - `expected enum or error set type for '.field' literal`：`.field` 简写缺少可判定期望类型。
  - `cannot compare enum '<A>' with '<B>'`：不同枚举类型或枚举与整数比较。
  - `non-exhaustive switch`：`switch` 未覆盖所有枚举字段且无 `else`。
- **验收**：
  - 正向：`e2e: run enum declaration switch and conversions`。
  - 负向：`e2e: reject duplicate or out of range enum values`。
- **实现**：`src/lexer.zig`、`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-TYPE-010 `union` 无标签联合

- **级别**：必须
- **语法**：
  ```ebnf
  union_decl    = "union" "{" union_field { "," union_field } ","? "}" ;
  union_field   = [ "pub" ] IDENT ":" type_expr ;
  union_literal = IDENT "{" "." IDENT "=" expr "}" | ".{" "." IDENT "=" expr "}" ;
  ```
- **静态语义**：`union` 声明无标签联合类型，至少有一个字段且字段名唯一；每个字段必须写类型且不能是 `struct {}`；不能直接递归包含自身，必须通过指针或切片间接；字段按声明顺序参与可见性检查，支持 `pub` 修饰（非 `pub` 字段仅定义文件可访问）；联合字面量必须且只能初始化一个字段，字段名和值类型必须匹配；无标签联合没有运行时 tag，也没有可 `switch` 的标签：对其使用 `switch` 报 `cannot switch on untagged union`，`==`/`!=` 报 `cannot compare untagged unions`；初值和赋值建立的“当前活动字段”是逻辑语义，只有最近初始化或写入的字段是有效字段，读取其他字段是未定义行为（需要安全判别时改用 `union(enum)`）；字段赋值 `u.field = expr` 写入该字段并成为活动字段；可在联合类型上定义方法。
- **动态语义**：所有字段共享同一块存储，起始偏移均为 0；写入活动字段后读取它得到写入值；读取非活动字段未定义；值复制按联合整体存储字节复制；`undefined` 只允许作为 `var u: U = undefined` 的占位，读取前必须整体或字段初始化。
- **ABI/降级**：布局为所有字段共享偏移 0 的存储区：对齐 = 字段最大对齐，大小 = `alignUp(max(字段大小), 对齐)`；降级为同样大小与对齐的字节存储（如 `[size x i8]` 或等大聚合）；字段读写在该存储起始处按字段类型加载/存储；目标 C ABI 的对应 `extern` 联合布局一致。
- **诊断**：
  - `union must have at least one field`：空联合。
  - `duplicate union field '<name>'`：字段重名。
  - `union field '<name>' cannot be struct {}`：空结构体作为联合字段。
  - `recursive union '<U>' must be indirected through pointer or slice`：非法递归联合。
  - `union literal must initialize exactly one field`：字面量缺字段或多字段。
  - `union literal has no field '<name>'`：字段不存在。
  - `cannot switch on untagged union`：对无标签联合使用 `switch`。
  - `cannot compare untagged unions`：对无标签联合使用 `==`/`!=`。
- **验收**：
  - 正向：`e2e: run untagged union literal field access and layout`。
  - 负向：`e2e: reject invalid union literal and switch on untagged union`。
- **实现**：`src/lexer.zig`、`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-TYPE-011 `union(enum)` 带标签联合

- **级别**：必须
- **语法**：
  ```ebnf
  tagged_union_decl = "union" "(" "enum" [ "(" int_str ")" ] ")" "{" tagged_field { "," tagged_field } ","? "}" ;
  tagged_field      = [ "pub" ] IDENT [ ":" type_expr ] ;
  tagged_literal    = IDENT "{" "." IDENT [ "=" expr ] "}" | ".{" "." IDENT [ "=" expr ] "}" ;
  ```
- **静态语义**：`union(enum)` 声明带自动枚举标签的联合，至少有一个变体且变体名唯一；每个变体是一个标签，`name: type_expr` 为带载荷变体（载荷类型不能是 `struct {}`），只写 `name` 为无载荷变体（单元变体，不占载荷空间）；自动标签的字段顺序等于变体声明顺序、标签值从 0 依次递增；可选标签底层整数类型写作 `union(enum(u8))`，缺省为 `u32`；变体名不能在联合声明中写显式标签值（`= n` 报错）；字面量必须且只能初始化一个变体：带载荷变体写 `U{ .field = expr }`，单元变体写 `U{ .field }`（不允许给单元变体写 `= expr`，也不允许给带载荷变体省略 `= expr`）；`switch` 必须穷尽所有变体或写 `else`，载荷变体可用 `pattern as v =>` 捕获载荷（`as _` 忽略载荷），单元变体不允许捕获（报 `cannot capture payload of unit variant`）；读取 `u.field` 时检查当前活动标签是否等于 `field`，不等时走 panic 路径输出 `panic: invalid union field access` 并 abort，相等时返回载荷（单元变体返回 `struct {}`）；对带载荷字段赋值 `u.field = expr` 会写入载荷并把标签切换为该字段，对单元变体字段赋值报错；不支持 `==`/`!=`（`cannot compare tagged unions`）；不能直接递归包含自身，须经指针/切片间接；可定义方法；`Result(T, E)` 与 `Optional(T)` 定义使用 `union(enum)` 语法表示，但作为 prelude 内建泛型保持 R-ERR-003/R-OPT-001 的专用布局（`i8` 标签与固定载荷偏移），其它用户声明的 `union(enum)` 使用本规则通用布局。
- **动态语义**：每个值包含一个活动标签与最多一个变体载荷；构造只写入选中变体并设置标签；`switch` 读取标签并仅在命中带载荷变体时读取载荷；字段读取校验标签，失败路径输出 `panic: invalid union field access` 并 abort；字段赋值切换标签并写入载荷；值复制复制标签与完整载荷存储。
- **ABI/降级**：布局为 `{ tag: BackingInt, payload: union 存储区 }`：标签固定在偏移 0，大小/对齐等于底层整数类型（默认 `u32` 为 4 字节/对齐 4）；载荷区偏移为 `alignUp(tag_size, max_payload_align)`，载荷区大小按 R-TYPE-010 的联合布局计算最大字段大小并对齐；若所有变体均为单元变体则省略载荷区，联合整体大小/对齐等于标签；整体对齐 = `max(tag_align, payload_align)`；降级为聚合结构体 `{ iN, [payload_size x i8] }`（或对应最大载荷类型）；字段访问先读取标签比较，再按载荷偏移加载/存储；`switch` 降级为标签比较与载荷提取；`Result`/`Optional` 按 R-ABI-003 单独降级。
- **诊断**：
  - `union(enum) must have at least one variant`：空带标签联合。
  - `duplicate union variant '<name>'`：变体重名。
  - `union payload cannot be struct {}`：载荷为空结构体。
  - `tagged union variant cannot have an explicit tag value`：变体写了 `= n`。
  - `union(enum) backing type must be an integer type`：标签底层类型非整数。
  - `tagged union literal must initialize exactly one variant`：字面量缺变体或多变体。
  - `tagged union literal has no variant '<name>'`：变体不存在。
  - `payload variant '<name>' requires a value`：带载荷变体省略 `= expr`。
  - `unit variant '<name>' does not accept a payload value`：单元变体写了 `= expr`。
  - `cannot capture payload of unit variant`：单元变体使用 `as name` 捕获。
  - `non-exhaustive switch`：`switch` 未覆盖所有变体且无 `else`。
  - `cannot compare tagged unions`：对带标签联合使用 `==`/`!=`。
  - 运行期：`panic: invalid union field access`（字段读取时标签不匹配，stderr 后 abort）。
  - `recursive union '<U>' must be indirected through pointer or slice`：非法递归联合。
- **验收**：
  - 正向：`e2e: run tagged union construction switch field access and layout`。
  - 负向：`e2e: reject invalid tagged union literals captures and field access`。
- **实现**：`src/lexer.zig`、`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`（`Result`/`Optional` 保持专用 lowering）
- **状态**：冻结

## 5. 错误与可选

### R-ERR-001 错误集与错误值

- **级别**：必须
- **语法**：
  ```ebnf
  error_set_decl = "error" "{" [ IDENT { "," IDENT } ] "}" ;
  error_union    = type_expr "|" type_expr ;
  error_literal  = "." IDENT ;
  ```
- **静态语义**：错误集是显式声明的类型联合，不通过函数体推断；`error{Empty, InvalidChar}` 定义标签集合；`A | B` 合并两个错误集；错误标签字面量 `.Tag` 具有上下文期望的错误集类型，且 `Tag` 必须属于该集合；窄错误集可赋值给包含其全部标签的宽错误集；错误集与具体错误载荷结构可由 `switch` 穷尽匹配；错误不能作为普通值无条件比较，只能通过 `switch` 标签匹配或 `Result` 解包。
- **动态语义**：错误集值携带单个错误标签 ID；`switch` 标签匹配比较该 ID；错误集并集求值后保留原标签。
- **ABI/降级**：错误集值降级为 `i32`；标签 ID 为标签 UTF-8 名称的 32 位 FNV-1a 哈希（offset basis `2166136261`，prime `16777619`，按字节异或后乘），同一程序内若两个不同标签 ID 冲突报编译诊断；`Result(T, E)` 的 `E` 载荷为该 `i32`；`struct { tag: error{...}, ... }` 的 `tag` 字段同样为该 `i32`。错误集并集不分配独立表示。
- **诊断**：
  - `unknown error tag '<Tag>'`：`.Tag` 不在期望错误集中。
  - `error tag id collision between '<A>' and '<B>'`：32 位标签哈希冲突。
  - `error set '<E>' cannot be assigned to '<F>'`：错误集不是目标子集。
- **验收**：
  - 正向：`e2e: run error set union and switch exhaustiveness`。
  - 负向：`sema rejects unknown error tag`。
- **实现**：`src/sema.zig`、`src/codegen.zig`（内部经 `TaggedView` 与 `union(enum)` 共享变体视图、`switch` 标签检查与标签比较）
- **状态**：冻结

### R-ERR-002 带载荷错误结构

- **级别**：必须
- **语法**：无
- **静态语义**：配对的错误载荷写作 `const E = struct { tag: error{...}, ... }`，可作为 `Result(T, E)` 的 `E`；构造使用普通结构体字面量；`switch` 匹配 `Result` 的 `.err as e =>` 后通过 `e.tag` 与其余字段访问载荷；`Result.map_err`、`or_else`、`context` 按普通错误类型处理；打印递归输出 `Name{ .tag = Tag, ... }`。
- **动态语义**：与普通结构体相同的字段语义；`tag` 字段保存错误标签 ID。
- **ABI/降级**：按普通结构体布局（R-ABI-002），不特殊处理；`tag` 字段占 4 字节对齐 4。
- **诊断**：
  - `error payload struct requires field 'tag' of error set type`：错误载荷结构缺少合法 `tag` 字段。
- **验收**：
  - 正向：`e2e: payload error struct printing and semantics`。
  - 负向：`e2e: reject invalid error payload struct`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-ERR-003 `Result(T, E)` 与组合子

- **级别**：必须
- **语法**：
  ```ebnf
  result_literal = ".{" ".ok" "=" expr "}" | ".{" ".err" "=" expr "}" ;
  ```
- **静态语义**：`Result(T, E)` 由 prelude 的 `pub fn Result(comptime T: type, comptime E: type) type` 以 `union(enum) { ok: T, err: E }` 定义，编译器 lowering 为内建泛型表示；成功值写 `.{ .ok = v }`，错误值写 `.{ .err = e }`；`T=struct {}` 写 `.{ .ok = .{} }`；只能通过 `switch` 穷尽解包或组合子访问载荷；没有 `try`、`?`、`catch`；传播必须显式写 `switch` + `return`；组合子：`Result.isOk(r)`/`Result.isErr(r)` 返回 `bool`；`Result.unwrapOr(r, default)` 要求 `T` 非 `struct {}`；`Result.toOptional(r)` 要求 `T` 非 `struct {}`；`Result.map(r, f)`、`Result.map_err(r, f)`、`Result.or_else(r, f)`、`Result.context(r, ctx)` 语义见 R-STD-001。
- **动态语义**：每个 `Result` 仅为 ok 或 err 之一；构造写入标签与对应载荷；组合子仅在对应标签下读取载荷。
- **ABI/降级**：布局为 `{ i8 tag, T_payload, E_payload }`，`tag` 固定 `0=ok`、`1=err`；`T` 或 `E` 为 `struct {}` 时载荷位为 `i8`；`tag` 偏移 0，ok 载荷偏移 `alignUp(1, align(T))`，err 载荷偏移 `alignUp(ok_end, align(E))`；整体对齐为各字段最大对齐；聚合返回遵循目标平台 C ABI（必要时由 LLVM 生成 `sret`）。
- **诊断**：
  - `switch on Result requires ok and err branches`：缺少穷尽分支。
  - `cannot use Result value directly`：未解包直接访问载荷。
- **验收**：
  - 正向：`e2e: optional and result combinators`（既有断言）。
  - 负向：`sema rejects non-exhaustive switch`。
- **实现**：`std/prelude.klang`、`src/sema.zig`、`src/codegen.zig`（内部经 `TaggedView` 与 `union(enum)` 共享变体视图、`switch` 标签模式校验与标签比较；保留 prelude 定义与 i8 标签专用布局）
- **状态**：冻结

### R-ERR-004 `panic` 与三层错误模型

- **级别**：必须
- **语法**：
  ```ebnf
  panic_call = "panic" "(" expr ")" ;
  ```
- **静态语义**：klang 的三层错误模型固定为：编译错误由编译器在构建阶段拒绝并输出诊断；运行时致命错误（panic）由运行时直接终止进程且不可恢复，覆盖数组/切片越界与逆序、移位量越界、整数算术溢出、除零/取余零、非法接口值、非法联合字段访问与显式 `panic`；可恢复错误只使用 `Result(T, E)`，由调用方显式 `switch` 解包并传播，`panic` 不转换为 `Result`，也不能被捕获或恢复；`panic` 是语言内建调用，接受 1 个字符串或字节切片参数（字符串字面量、`[]const u8`/`[]u8` 或 `[N]u8`），返回类型 `struct {}` 供语句位置使用，参数数量或类型不符报编译诊断；`panic` 仅用于运行期，不进入 comptime 求值白名单。
- **动态语义**：调用 `panic` 或任一运行时检查失败时，先刷新 stdout，将 stdout 重定向到 stderr（文件描述符 1 指向 2），向 stderr 输出 `panic: ` 前缀、参数字节原样内容与换行，再刷新 stderr 并调用 C `abort()` 以非零异常终止进程；终止前不执行任何 `defer`、不返回调用方、不执行后续语句，错误不可由 `Result` 或 `switch` 恢复。
- **ABI/降级**：`panic` 降级为调用运行时辅助函数 `@klang.panic(ptr %msg, i64 %len)`；运行时检查分别调用 `@klang.bounds_fail`、`@klang.iface_fail`、`@klang.union_fail`、`@klang.shift_fail`、`@klang.overflow_fail`、`@klang.div_zero_fail`，这些辅助函数统一转调 `@klang.panic` 传入对应的静态消息与长度；`@klang.panic` 在 Windows 调用 `_dup2(2, 1)`、其他目标调用 `dup2(2, 1)`，并以 `@fflush`/`@printf`/`@putchar` 输出后调用 `@abort`；整数溢出与除零检查的降级见 R-EXPR-002。
- **诊断**：
  - `'panic' expects 1 argument, found <n>`：参数数量不为 1。
  - `'panic' expects a string argument, found '<T>'`：参数类型不是字符串或字节切片。
  - 运行期：`panic: <message>` 输出到 stderr 并 abort；内建消息包括 `panic: index out of bounds`、`panic: shift amount out of range`、`panic: integer overflow`、`panic: division by zero`、`panic: invalid interface value`、`panic: invalid union field access`、`panic: reached unreachable`。
- **验收**：
  - 正向：`e2e: explicit panic prints stderr and aborts`、`e2e: runtime panic on overflow division and bounds`。
  - 负向：`e2e: reject invalid panic calls`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-OPT-001 `Optional(T)`

- **级别**：必须
- **语法**：
  ```ebnf
  optional_literal = ".{" ".some" "=" expr "}" | ".{" ".none" "}" ;
  ```
- **静态语义**：`Optional(T)` 由 prelude 的 `pub fn Optional(comptime T: type) type` 以 `union(enum) { some: T, none }` 定义并 lowering 为内建泛型表示；`T` 不得为 `struct {}`；只能通过 `switch` 穷尽解包或组合子访问；没有 `?T` 语法与 `orelse` 糖；组合子：`Optional.unwrapOr(opt, default)`、`Optional.map(opt, f)`、`Optional.isSome(opt)`、`Optional.isNone(opt)`、`Optional.mapOr(opt, default, f)`（`f: fn(T) U` 且 `U` 非 `struct {}`）；`T` 与 `Result(T, E)` 语义分离。
- **动态语义**：`Optional` 仅为 some 或 none 之一；`map` 在 some 时调用函数并包装结果、none 时返回 `.none`；`mapOr` 在 some 时调用 `f` 返回结果、none 时返回 `default`。
- **ABI/降级**：布局 `{ i8 tag, payload }`，`tag` 固定 `0=none`、`1=some`；payload 偏移 `alignUp(1, align(T))`；`T` 为 `struct {}` 时载荷占 `i8`（但类型本身禁止）；整体按目标 C ABI 返回。
- **诊断**：
  - `Optional payload cannot be struct {}`：载荷为空结构体。
  - `switch on Optional requires some and none branches`：缺少穷尽分支。
- **验收**：
  - 正向：`e2e: run error sets result optional propagation`、`e2e: optional and result combinators`。
  - 负向：`sema rejects non-exhaustive switch`。
- **实现**：`std/prelude.klang`、`src/sema.zig`、`src/codegen.zig`（内部经 `TaggedView` 与 `union(enum)` 共享变体视图、`switch` 标签模式校验与标签比较；保留 prelude 定义与 i8 标签专用布局）
- **状态**：冻结

## 6. 函数、入口与方法

### R-FN-001 函数声明、调用与返回路径

- **级别**：必须
- **语法**：
  ```ebnf
  fn_decl    = "fn" IDENT "(" [ param_list ] ")" [ type_expr ] [ where_clause ] block ;
  param_list = param { "," param } ;
  param      = [ "comptime" ] IDENT ":" type_expr [ where_clause ] ;
  where_clause = "where" IDENT ":" IDENT [ "(" type_args ")" ] ;
  return_stmt = "return" [ expr ] ;
  ```
- **静态语义**：函数参数与返回值必须显式写类型（无返回值写 `struct {}` 或省略返回类型等价于 `struct {}`）；支持递归与前向引用；非 `struct {}` 返回类型的函数必须在所有可能继续的路径显式返回，否则报 `missing return in function '<name>'`；返回类型为 `struct {}` 的函数允许执行到函数体末尾并隐式返回 `.{}`；`return` 表达式类型必须与返回类型一致；函数调用实参与形参按位置逐一匹配。
- **动态语义**：调用求值实参后创建栈帧，执行函数体；`return expr` 求值后执行所有 `defer` 清理并返回；`struct {}` 函数末尾执行清理后返回空结构体值。
- **ABI/降级**：除 `main` 与 `extern fn` 外所有内部 klang 函数带隐藏首参 `ptr %env`；函数返回遵循目标 C ABI 的聚合返回规则；`defer` 清理块插入所有退出路径前。
- **诊断**：
  - `missing return in function '<name>'`：非 `struct {}` 函数存在未返回路径。
  - `expected type '<T>', found '<U>'`：实参或返回值类型不匹配。
  - `wrong number of arguments`：实参数量不符。
- **验收**：
  - 正向：`e2e: run functions recursion`。
  - 负向：`sema rejects missing return`（既有单元测试）。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-FN-002 `main` 入口与 `ProcessError` 运行时

- **级别**：必须
- **语法**：`fn main() Result(struct {}, ProcessError)`。
- **静态语义**：可执行项目入口仅允许 `fn main() Result(struct {}, ProcessError)`，无参数，不可为泛型或 comptime 函数；其他签名（包括 `fn main()`、`fn main() struct {}`、`fn main() i32`、`Result(i32, ProcessError)`、错误类型非 `ProcessError`）报 `main must return 'Result(struct {}, ProcessError)'`；`ProcessError` 是内置结构：`struct { tag: error{Usage, NotFound, Io, Failed}, code: u8, message: []const u8 }`；`main` 必须每条路径显式返回：成功写 `return .{ .ok = .{} }`，失败写 `return .{ .err = .{ .tag = ..., .code = ..., .message = ... } }`；末尾未返回报 `missing return in function 'main'`，裸 `return` 报 `missing return value in function returning 'Result(struct {}, ProcessError)'`；领域错误必须在 `main` 内显式映射为 `ProcessError`，不做隐式转换。
- **动态语义**：返回 `.ok` 时进程退出码为 0；返回 `.err` 时先执行 `main` 内所有 `defer`，刷新 stdout 并重定向到 stderr，再向 stderr 输出 `error: <Tag>: <message>`（`message` 为空输出 `error: <Tag>`），以 `code` 退出（`code` 为 0 时归一为 1，`code` 为 1..255 原样使用）。
- **ABI/降级**：入口包装函数调用 `main`，读取 `Result` 的 `tag` 与载荷，`ok` 调用退出 0，`err` 按上述输出后退出；Windows 目标在入口调用 `_setmode(1, 32768)` 与 `_setmode(2, 32768)` 将 stdout/stderr 切换为二进制模式。
- **诊断**：
  - `missing main function`：项目无可执行入口。
  - `main must return 'Result(struct {}, ProcessError)'`：入口签名不合法。
  - `missing return value in function returning 'Result(struct {}, ProcessError)'`：裸 `return`。
- **验收**：
  - 正向：`e2e: main Result ok exits zero`（既有断言）。
  - 负向：`e2e: main ProcessError prints stderr and maps exit code`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-METH-001 方法：外置函数与接收者语法糖

- **级别**：必须
- **语法**：
  ```ebnf
  method_decl = "fn" "(" param_list ")" IDENT "(" param_list ")" [ type_expr ] block ;
  method_call = postfix "." IDENT "(" args ")" ;
  ```
- **静态语义**：方法不是语言实体，`fn (self: T) name(...) R` 与 `fn name(self: T, ...) R` 完全等价，按首参接收者类型区分同名方法；无 `impl` 块、无孤儿规则、无同包约束；任何模块可给任何类型写函数；`x.f()` 解析顺序为当前模块 → 导入模块 → 显式限定 `mod.f(x)`；存在多个候选且无法唯一确定时报歧义编译错误，要求显式模块路径；接收者首参为 `*T` 且接收者为可变左值时自动取址，首参为值类型且接收者为指针时自动解引用；接收者语法糖纯展开为普通函数调用，不改控制流。
- **动态语义**：`x.f(args)` 等价于 `f(x, args)`，自动取址/解引用仅改变实参指针值，不改变求值顺序（接收者先求值）。
- **ABI/降级**：方法按普通函数符号生成；接收者作为第一个显式参数，隐藏 `env` 仍为首个隐藏参数。
- **诊断**：
  - `ambiguous method '<name>'`：存在多个候选方法。
  - `method '<name>' not found for type '<T>'`：无匹配方法。
  - `cannot take address of immutable receiver`：值接收者需自动取址但接收者不可变。
- **验收**：
  - 正向：`e2e: run method sugar`。
  - 负向：`sema rejects duplicate method for same receiver`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

## 7. 接口：声明、显式构造与动态分发

### R-IFACE-001 `interface` 声明与 `Self`

- **级别**：必须
- **语法**：
  ```ebnf
  iface_decl = "interface" IDENT [ "(" param_list ")" ] "{" { iface_item } "}" ;
  iface_item = fn_signature | "type" IDENT ;
  fn_signature = "fn" IDENT "(" [ param_list ] ")" [ type_expr ] ;
  ```
- **静态语义**：`interface` 不携带数据、不参与继承、不要求 `implements` 声明；`Self` 是接口方法签名中的占位类型，表示实现者自身类型；方法签名可在外层、指针、切片/数组、`Optional`、`Result`、函数类型中使用 `Self`；接口体内可声明关联类型 `type Item`；接口可声明 `comptime` 参数成为泛型接口；接口方法只有签名没有函数体；接口类型可作为变量类型、参数类型、返回值类型与结构体字段类型。
- **动态语义**：无
- **ABI/降级**：每个接口生成接口值类型 `%klang.iface.<Name> = { ptr, ptr }` 与 vtable 类型 `%klang.vtable.<Name> = { ptr, ... }`；命名规则见 R-IFACE-003/R-IFACE-004。
- **诊断**：
  - `interface method '<m>' must have a signature`：接口方法带函数体。
  - `unknown associated type '<Item>'`：使用未声明关联类型。
- **验收**：
  - 正向：`e2e: interface value construction and dynamic Self dispatch`、`e2e: run interfaces vtable and dynamic dispatch`。
  - 负向：`e2e: reject unsupported language constructs`（接口方法体被拒绝）。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-IFACE-002 动态接口值的显式构造

- **级别**：必须
- **语法**：`InterfaceName.from(T, value)`（泛型接口写 `InterfaceName(args).from(T, value)`）。
- **静态语义**：动态接口值必须通过 `Interface.from(T, value)` 显式构造，禁止任何隐式转换为接口值；构造点检查 `T` 的方法集：每个接口方法必须有对应 `T` 方法，接收者形式（`*Self`、`*const Self`、`Self`）、参数类型与返回类型逐一匹配（含 `Self` 与关联类型绑定）；第二参数可以是 `*T`/`*const T` 指针（共享原值）或具体 `T` 值（运行时堆拷贝并持有）；构造失败报 `type '<T>' does not satisfy interface '<I>'`，并列出缺失或签名不匹配的方法；构造通过生成该 `T` 对应的 vtable。
- **动态语义**：`value` 为指针时接口值 `data` 指针直接指向该具体值；`value` 为具体值时运行时在堆上复制一份具体值，`data` 指向副本；接口值复制仅复制 `{data, vtable}` 两个指针，不复制或释放具体值。
- **ABI/降级**：接口值布局 `{ptr data, ptr vtable}`；`from` 生成 vtable 全局常量 `@klang_vtable_<If>.N` 与构造指令；指针参数直接使用原指针，值参数生成堆拷贝。
- **诊断**：
  - `type '<T>' does not satisfy interface '<I>'`：方法集不满足。
  - `missing method: <signature>`：缺失方法，跟随上条诊断输出。
  - `method '<m>' has incompatible signature`：接收者或参数/返回类型不匹配。
- **验收**：
  - 正向：`e2e: generic interface constraints and associated type dispatch`（既有断言）。
  - 负向：`e2e: build errors for generic types and associated types`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-IFACE-003 动态接口值的布局与所有权

- **级别**：必须
- **语法**：无
- **静态语义**：动态接口值运行时表示固定为 `{data: *anyopaque, vtable: *const VTable}`，两个字段均为指针宽度；接口值按值传递与赋值只复制这两个指针；`Interface.from(T, &value)` 共享原值，调用方必须保证具体值生命周期覆盖所有接口值使用；`Interface.from(T, value)` 产生堆副本，接口值使用期间独立于原值；v0.1 不提供接口值的自动析构或释放接口，值参数构造的堆副本由实现分配并保持到进程结束（生命周期由运行时管理，不要求用户释放）。
- **动态语义**：通过接口值调用方法时读取 `data` 与 `vtable` 两个字段；空 `data` 或非法 `vtable` 触发 R-IFACE-007 的运行时校验。
- **ABI/降级**：接口值降级为 `%klang.iface.<Name> = type { ptr, ptr }`；字段 0 为 `data`、字段 1 为 `vtable`；跨模块一致。
- **诊断**：
  - `cannot construct interface from temporary value by pointer`：对临时值传 `&temp`（指针要求左值）。
- **验收**：
  - 正向：`e2e: interface value construction and dynamic Self dispatch`。
  - 负向：`e2e: reject interface construction from temporary address`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-IFACE-004 vtable 布局与动态调用

- **级别**：必须
- **语法**：无
- **静态语义**：每个接口（及其具体构造绑定）生成一个 vtable 类型，字段为指向方法的函数指针，顺序严格等于接口声明中 `fn` 方法出现的顺序（关联类型 `type` 不占 vtable 槽位）；每个槽位指向针对具体类型 `T` 生成的 thunk；动态调用 `r.method(args...)` 从接口值 `vtable` 读取第 `i` 个函数指针，传入 `data` 与实参；vtable 布局由接口声明决定，跨模块稳定。
- **动态语义**：thunk 首参接收 `data`：接收者为 `*Self`/`*const Self` 时把 `data` 转为对应指针，接收者为 `Self` 时把 `data` 指向的具体值按值加载；调用具体类型方法后按签名转换返回（含 `Self` 嵌套）。
- **ABI/降级**：vtable 类型降级为 `%klang.vtable.<Name> = type { ptr, ptr, ... }`；vtable 全局常量为 `private constant`，每方法每构造点一个 thunk 符号 `@klang_iface_<Name>_<vtable_index>_<method_index>`；动态调用通过 GEP 读取 vtable 槽并间接调用。
- **诊断**：
  - `dynamic call on unbound associated type method`：未绑定关联类型的接口值调用关联类型方法。
- **验收**：
  - 正向：`e2e: run interfaces vtable and dynamic dispatch`。
  - 负向：`e2e: build errors for generic types and associated types`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-IFACE-005 关联类型 `Self.Item`

- **级别**：必须
- **语法**：
  ```ebnf
  assoc_decl  = "type" IDENT ;
  assoc_use   = "Self" "." IDENT ;
  ```
- **静态语义**：接口体内 `type Item` 声明关联类型；接口方法签名可使用 `Self.Item`；动态构造 `Interface.from(T, value)` 时按 `T` 的方法集推导并绑定 `Self.Item` 到具体类型，并检查所有方法中同一 `Self.Item` 绑定一致；绑定后的接口值类型携带该绑定，动态调用解析绑定类型；未绑定关联类型的接口值调用 `Self.Item` 方法报错；泛型函数体内 `Self.Item` 按具体类型方法集绑定，未绑定报错；静态 `where T: Interface` 约束按方法逐一统一 `Self.Item` 与实现方法的具体类型并要求跨方法一致。
- **动态语义**：关联类型的绑定仅存在于编译期；运行时关联类型方法的参数/返回值按具体类型布局进行装箱、解包与传递。
- **ABI/降级**：绑定接口类型生成独立的 `%klang.iface.<Name>_<binding>` 与 vtable；thunk 按绑定后的具体类型签名转换；未绑定接口值不生成关联方法 thunk。
- **诊断**：
  - `associated type '<Item>' is not bound for interface '<I>'`：动态调用未绑定关联类型方法。
  - `inconsistent associated type binding for '<Item>'`：不同方法统一出不同具体类型。
- **验收**：
  - 正向：`e2e: generic interface constraints and associated type dispatch`（既有断言）。
  - 负向：`e2e: build errors for generic types and associated types`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-IFACE-006 静态约束与泛型接口

- **级别**：必须
- **语法**：`where T: Interface` 或 `where T: GenericInterface(args)`。
- **静态语义**：`where T: Interface` 是静态结构化约束，不要求 `implements` 或 `Interface.from`，在泛型实例化点检查 `T` 的方法集（方法名、接收者形式、参数与返回类型、`Self`/关联类型一致性），匹配失败在实例化点报错；满足时直接单态化静态分发方法调用；`where T: GenericInterface(args)` 先按 `args` 实例化泛型接口，再执行同样结构化匹配；接口声明中的泛型参数支持类型参数与 comptime 值参数；`where` 仅支持单个 comptime 类型参数、单个接口约束，多参数联合约束与值参数约束见 R-GEN-004（非目标）。
- **动态语义**：静态约束调用在编译期展开为具体类型的方法调用，无 vtable 与运行时类型检查；动态接口值调用仍走 R-IFACE-004。
- **ABI/降级**：单态化后无泛型参数残留，直接生成具体函数调用或内联 thunk；不生成接口值装箱，除非方法签名本身包含接口类型。
- **诊断**：
  - `type '<T>' does not satisfy interface '<I>'`：实例化点方法集不匹配。
  - `'where' constraint must refer to a comptime type parameter`：`where` 未约束类型参数。
  - `value parameter constraints are not supported`：对 comptime 值参数写 `where`。
- **验收**：
  - 正向：`e2e: run generic functions static dispatch and if statements`、`e2e: generic interface constraints and associated type dispatch`。
  - 负向：`sema rejects generic constraint not satisfied`。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-IFACE-007 动态接口值运行时校验

- **级别**：必须
- **语法**：无
- **静态语义**：动态接口方法调用前必须校验接口值 `data` 非空且 `vtable` 属于该接口或其绑定接口的已知 vtable 集合；校验仅针对可能由未初始化或非法构造得到的接口值，所有合法 `from` 构造的接口值必然通过；校验失败走 panic 路径输出 `panic: invalid interface value` 并 abort。
- **动态语义**：调用点检查 `data != null` 且 `vtable` 等于该接口任一已注册 vtable 指针；通过后执行 R-IFACE-004 的间接调用；失败调用运行时失败路径终止进程。
- **ABI/降级**：校验降级为空指针比较与 vtable 指针相等比较链；失败调用 `@klang.iface_fail` 经 `@klang.panic` 输出消息并 abort。
- **诊断**：
  - 运行期：`panic: invalid interface value`（stderr + abort）。
- **验收**：
  - 正向：`e2e: interface value construction and dynamic Self dispatch`。
  - 负向：`e2e: run interfaces vtable and dynamic dispatch`（运行时非法接口值校验路径）。
- **实现**：`src/codegen.zig`
- **状态**：冻结

### R-IFACE-008 嵌套 `Self` 的转换

- **级别**：必须
- **语法**：无
- **静态语义**：接口方法签名中的 `Self` 出现在顶层、`*Self`/`*const Self`、切片、数组、`Optional`、`Result`、函数类型时，动态构造与动态分发必须递归替换为具体类型 `T`；thunk 在接口值与具体值之间递归转换：顶层 `Self` 装箱/解包，指针到 `Self` 分配接口值单元，切片/数组逐元素转换，`Optional`/`Result` 按标签转换载荷，函数类型生成适配 trampoline 转换参数与返回值；递归转换必须保持值与所有权语义。
- **动态语义**：动态调用时 thunk 对每个嵌套位置执行对应转换；`Optional.none` 与 `Result.err` 分支不转换无关载荷；函数 trampoline 在调用时转换实参与返回值。
- **ABI/降级**：thunk 符号与接口 vtable 同布局；嵌套转换在 thunk 内以 GEP/加载/存储/标签分支/逐元素循环及调用生成；trampoline 生成内部函数符号。
- **诊断**：
  - `type '<T>' does not satisfy interface '<I>'`：嵌套位置的 `Self` 具体类型无法统一或不匹配。
- **验收**：
  - 正向：`e2e: generic inference static methods and nested Self dispatch`（既有断言）。
  - 负向：`e2e: generic inference static methods and nested Self dispatch`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

## 8. 泛型与 comptime

### R-GEN-001 泛型函数、单态化与类型实参推断

- **级别**：必须
- **语法**：
  ```ebnf
  generic_fn = "fn" IDENT "(" [ param_list ] ")" [ type_expr ] block ;
  type_args  = type_expr { "," type_expr } ;
  call_args  = [ type_args "," ] expr { "," expr } ;
  ```
- **静态语义**：`comptime T: type` 声明类型参数；`comptime n: T` 声明编译期值参数；泛型函数调用可显式写全部类型/值实参，也可省略并从运行时实参推断（直接类型参数以及切片/数组/指针/Optional/Result/泛型结构体/接口/元组/函数类型内递归统一，冲突或无法推断报错）；推断成功后按具体类型与值单态化函数体并生成特化函数；不生成运行时类型对象或动态分发；泛型函数值必须显式写类型实参 `f(T)` 且要求函数有运行时参数。
- **动态语义**：每次调用直接调用单态化后的具体函数；comptime 值参数以常量立即数进入函数体。
- **ABI/降级**：单态化先于 LLVM IR 生成；特化函数名包含具体类型编码；无泛型参数残留；同一实例化在编译单元内复用。
- **诊断**：
  - `cannot infer type parameter '<T>'`：无法从实参推断类型参数。
  - `conflicting type arguments for '<T>'`：推断冲突。
  - `expected type argument`：显式类型实参位置传入值或数量不匹配。
  - `not a comptime value`：值参数实参不是编译期常量。
- **验收**：
  - 正向：`e2e: run generic functions static dispatch and if statements`、`e2e: generic inference static methods and nested Self dispatch`。
  - 负向：`e2e: build errors for milestone 5 generics and if statements`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-GEN-002 泛型结构体

- **级别**：必须
- **语法**：
  ```ebnf
  generic_struct = "struct" "(" param_list ")" "{" { field_decl } "}" ;
  instance_type  = IDENT "(" type_args ")" ;
  composite_lit  = IDENT [ "(" type_args ")" ] "{" [ field_init_list ] "}" ;
  ```
- **静态语义**：泛型结构体参数可混合类型参数与 comptime 值参数（如 `struct(comptime T: type, comptime N: i32)`）；实例化写作 `Box(i32)` / `Box(i32, 3)`，在类型注解、复合字面量、静态方法 `from` 与 `where T: Box(3)` 约束中按声明参数类型求值并替换；值参数可用于字段/方法签名/数组长度等类型位置；类型实参位置传入值或值实参类型不匹配报错；复合字面量可省略类型实参 `Box{ .value = 5 }` 并从字段值推断类型参数（无法推断报错）；泛型结构体支持字段读写/嵌套、接收者方法、递归经指针/切片间接；打印显示 `Box{ ... }`。
- **动态语义**：每个具体实例化是独立具体类型布局与函数集合；同名字段与值语义遵循 R-TYPE-003；运行时无泛型标记。
- **ABI/降级**：每个实例化生成独立的 `%struct.<name>` 与单态化方法；布局按具体字段类型应用 R-ABI-002；值参数在实例化时以常量替换。
- **诊断**：
  - `generic type '<G>' requires type arguments`：未提供参数且无法推断。
  - `type argument '<n>' must be comptime value`：值参数实参不可编译期求值或类型不符。
- **验收**：
  - 正向：`e2e: comptime value params in generic types and array lengths`（既有断言）。
  - 负向：`e2e: build errors for generic types and associated types`。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-GEN-003 `where` 约束的检查时机

- **级别**：必须
- **语法**：`where T: Interface` / `where T: GenericInterface(args)`。
- **静态语义**：约束写在函数/类型签名中，不藏在函数体；约束只能引用前面的 comptime 类型参数；约束目标必须是接口类型（可带泛型实参）；在泛型实例化点（调用点、类型实例化点、复合字面量推断完成点）检查方法集结构化匹配；检查内容包括方法名、接收者形式、参数与返回类型、`Self` 展开及关联类型跨方法一致性；不要求 `implements` 声明；不生成运行时约束检查。
- **动态语义**：无
- **ABI/降级**：无
- **诊断**：
  - `'where' constraints require a comptime parameter`：`where` 前无 comptime 参数。
  - `'where' constraint must refer to the preceding parameter`：约束名与前一参数不一致。
  - `expected interface name in 'where' constraint`：约束目标不是接口。
- **验收**：
  - 正向：`parse generic function where constraint and if statement`（既有单元测试改名为 if statement 后）。
  - 负向：`e2e: reject unsupported language constructs`（非法 `where` 约束目标报语法错误）。
- **实现**：`src/parser.zig`、`src/sema.zig`
- **状态**：冻结

### R-GEN-004 `where` 多约束与值参数约束（非目标）

- **级别**：禁止
- **语法**：无
- **静态语义**：本版本不支持同一参数写多个 `where` 约束、多个类型参数联合约束、对 comptime 值参数写约束、约束目标为非接口类型；出现上述形式必须报错而非忽略或猜测。
- **动态语义**：无
- **ABI/降级**：无
- **诊断**：
  - `multiple where constraints are not supported`：单个参数多个约束。
  - `where constraint target must be an interface`：约束目标非接口。
  - `value parameter constraints are not supported`：约束值参数。
- **验收**：
  - 正向：`parse generic function where constraint and if statement`（既有单元测试）。
  - 负向：`parse generic function where constraint and if statement`（单约束正向覆盖；多约束为非目标，不在本版本支持范围）。
- **实现**：`src/parser.zig`、`src/sema.zig`
- **状态**：非目标

### R-CT-001 `comptime` 函数、表达式与类型函数

- **级别**：必须
- **语法**：
  ```ebnf
  comptime_fn   = [ "pub" ] "comptime" "fn" IDENT "(" [ param_list ] ")" type_expr block ;
  comptime_expr = "comptime" expr ;
  type_expr_fn  = "pub" "fn" IDENT "(" param_list ")" "type" block ;
  ```
- **静态语义**：`comptime fn` 只能在 comptime 上下文调用，运行期调用报错；`comptime <expr>` 在语义分析阶段求值并替换为常量；`type` 可作为 comptime 函数返回类型；`Result`/`Optional` 在 `std/prelude.klang` 中以 `union(enum)` 语法定义（分别为 `ok: T, err: E` 与 `some: T, none`），由编译器识别为内建泛型并采用 R-ERR-003/R-OPT-001 的专用布局，不在类型解析中按名称硬编码；用户声明的普通 `enum`/`union`/`union(enum)` 按 R-TYPE-009～R-TYPE-011 处理；comptime 求值在代码生成之前完成，是部分求值而非宏系统，不生成字符串拼接代码；运行时局部变量初始化为 comptime 可求值表达式且未取址/捕获时可在后续 comptime 上下文引用其常量值。
- **动态语义**：编译期已完成求值的表达式在运行时无指令（使用常量）；comptime 函数不生成运行时函数体。
- **ABI/降级**：comptime 值降级为 LLVM 常量；类型函数仅影响类型解析与单态化，不生成 IR。
- **诊断**：
  - `comptime function '<name>' can only be called in comptime context`：运行期调用。
  - `expected comptime expression`：`comptime` 后缺少表达式。
- **验收**：
  - 正向：`e2e: comptime control flow and generic calls`（既有断言）。
  - 负向：`e2e: build errors for comptime evaluation`。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-CT-002 comptime 求值能力与限制

- **级别**：必须
- **语法**：无
- **静态语义**：comptime 解释器必须支持：整型/布尔/浮点/字符串字面量、枚举值与联合值字面量；局部变量与赋值/复合赋值；`if` 语句（只能作语句）/`while`/`for`（整数范围与数组/字符串源）/`switch`/`return`/`break`/`continue`/`defer`；算术/位运算/移位/比较/逻辑（短路）；数组/结构体/元组/枚举/联合字面量、索引、字段访问、枚举转换、`.len` 与 `for` 迭代；comptime 函数与纯函数递归调用；comptime 泛型函数调用与值参数；`comptime` 整数范围检查、除零/溢出诊断；局部 `const`/`var` 可求值初始化、简单/复合赋值常量传播、聚合字段/索引路径（含嵌套路径）与元组解构赋值传播、取址后自身赋值传播、闭包不可变/可变捕获只读传播；循环迭代上限为 100000 次，超过报 `comptime loop iteration limit exceeded`；运行时赋值、对捕获变量赋值、指针写入、运行时调用、路径/右值不可编译期求值时使相关常量失效，后续引用报 `not a compile-time constant`。
- **动态语义**：无（均在编译期求值）。
- **ABI/降级**：comptime 求值结果直接作为常量进入 IR；常量失效时不生成错误 IR，而是使后续 comptime 引用编译失败。
- **诊断**：
  - `comptime loop iteration limit exceeded`：循环超限。
  - `not a compile-time constant`：引用已失效或不可求值变量。
  - `division by zero in comptime expression`：编译期除零。
  - `integer overflow in comptime expression`：编译期整数溢出。
- **验收**：
  - 正向：`e2e: comptime aggregate field index propagation`（既有断言）。
  - 负向：`e2e: build errors for comptime evaluation`。
- **实现**：`src/sema.zig`
- **状态**：冻结

### R-CT-003 comptime 常量传播规则

- **级别**：必须
- **语法**：无
- **静态语义**：局部 `const` 与 `var` 的初始化表达式在编译期可求值时记录常量值，可用于后续 `comptime` 表达式、数组长度与编译期下标；简单赋值 `x = expr` 与复合赋值 `x += expr` 等右值可编译期求值且变量未取址/捕获时更新常量值（支持 `x = x + 1` 链式传播）；结构体字段/数组索引路径（含嵌套路径）与元组解构赋值在根变量常量有效、未取址/捕获、索引与右值可编译期求值时复制并更新聚合常量；取可变地址 `&x` 或闭包捕获变量时保留当前常量值供只读 comptime 求值（捕获可变变量同样保留当前值）；一旦发生指针写入、运行时调用、运行时赋值或对捕获变量赋值，清除相关变量常量值；规则必须与 R-CT-002 的诊断一致。
- **动态语义**：无
- **ABI/降级**：无
- **诊断**：
  - `not a compile-time constant`：常量失效或不可求值。
- **验收**：
  - 正向：`e2e: comptime address-taken assignment propagation`（既有断言）。
  - 负向：`e2e: comptime captured mutable read propagation`（既有负向断言）。
- **实现**：`src/sema.zig`
- **状态**：冻结

### R-CT-004 comptime 标准库求值白名单

- **级别**：必须
- **语法**：无
- **静态语义**：comptime 解释器允许求值以下标准库函数：`std.string.eql`、`startsWith`、`endsWith`、`contains`、`trim`（ASCII 空白裁剪）；`std.iter.count`、`any`、`all`、`fold`，源支持数组常量、字符串常量与整数范围 `a..b`，谓词/归约函数支持命名纯函数（`any`/`all` 短路并返回 `bool`，`fold` 以函数名归约）；结果可用于 comptime 表达式与数组长度；非字符串参数报 `string arguments`；非字符串/数组/范围参数报 `string or array argument` 或 `range bounds must be integers`；非 bool 谓词报 `predicate must return bool`。
- **动态语义**：无
- **ABI/降级**：无
- **诊断**：
  - `std.string comptime functions require string arguments`：字符串函数参数非字符串。
  - `std.iter.count requires a string or array argument`：count 参数非法。
  - `range bounds must be integers`：范围边界非整数。
  - `predicate must return bool`：谓词返回非 `bool`。
- **验收**：
  - 正向：`e2e: comptime std iter range source`（既有断言）。
  - 负向：`e2e: comptime std string functions`。
- **实现**：`src/sema.zig`
- **状态**：冻结

## 9. 内存模型与类型转换

### R-MEM-001 显式分配与 `std.mem.Allocator`

- **级别**：必须
- **语法**：无
- **静态语义**：所有堆分配必须显式传入 `std.mem.Allocator`，禁止隐式分配、全局 allocator 状态与隐式清理；`std.mem.Allocator` 布局与回调方法：`alloc(T, n) Result([]T, AllocError)`、`dupe(T, slice) Result([]T, AllocError)`、`realloc(slice, n) Result([]T, AllocError)`（按元素类型 `T` 的尺寸计算字节数 `n * sizeof(T)`，保留前 `min(slice.len, n)` 个元素）、`free(slice|ptr) struct {}`；`Allocator.init(ctx, alloc, free, realloc)` 构造自定义分配器，回调签名分别为 `fn(*u8, usize) Optional(*u8)`、`fn(*u8, *u8) struct {}`、`fn(*u8, *u8, usize) Optional(*u8)`；内置 `std.heap.page_allocator` 在回调为空时回退 `malloc`/`free`/`realloc`；内置 `AllocError = error{OutOfMemory}`；`alloc` 在 `n=0` 时分配 1 字节，失败或回调返回 `.none` 时返回 `.err = .OutOfMemory`；`realloc` 失败保留原切片；除列出的静态/实例方法外其他方法报错。
- **动态语义**：`std/mem.klang` 实现 `Allocator.init`、`alloc`、`dupe`、`realloc`、`free` 的外层逻辑：`alloc` 计算 `sizeof(T)` 与字节数后调用回调并返回指向新内存的切片（长度 `n`）；`dupe` 分配后复制；`realloc` 按 `n * sizeof(T)` 字节调用回调重分配，成功返回长度 `n` 的切片，失败返回 `.err = .OutOfMemory` 且保留原切片；`free` 调用回调释放；失败路径不泄漏新分配并保持原值；Allocator 可按值传递/存储。
- **ABI/降级**：`%klang.allocator = type { ptr, ptr, ptr, ptr }`，依次为 `ctx`、`alloc_fn`、`free_fn`、`realloc_fn`；`page_allocator` 为零值；捕获型闭包回调经 `%klang.alloc_ctx` 与 `@klang.alloc_adapt`/`@klang.free_adapt`/`@klang.realloc_adapt` 适配，保持 4 指针布局；编译器仅保留 allocator 布局、`page_allocator` 常量、回调适配与 raw 分配 / 重分配 / 释放原语。
- **诊断**：
  - `unknown Allocator method '<name>'`：未支持的 Allocator 方法。
  - `allocator callback signature mismatch`：`Allocator.init` 回调签名不符。
- **验收**：
  - 正向：`e2e: run allocator alloc and free`、`e2e: run allocator dupe and realloc`、`e2e: custom allocator callbacks`、`e2e: allocator typed realloc scales by element size`、`e2e: allocator typed realloc failure keeps original slice`、`e2e: std.mem Allocator dupe free pointer and failure paths`。
  - 负向：`sema rejects invalid allocator calls`。
- **实现**：`std/mem.klang`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-CAST-001 类型转换函数

- **级别**：必须
- **语法**：无
- **静态语义**：没有 `@intCast`/`@truncate` 等编译器内建；转换全部由标准库函数提供：
  - `T.from(x)`：支持整数↔整数、整数→浮点、浮点→整数、浮点↔浮点；检查范围，不可表示返回 `Result(T, CastError)`，`CastError = error{Overflow}`；浮点→整数按截断向零取整，`NaN` 或无穷或截断后越界返回 `.Overflow`；浮点窄化允许 `NaN` 与无穷（保留对应值或返回 `.Overflow` 仅当目标格式无法表示该有限值）；浮点宽化不失败。
  - `T.truncate(x)`：同类整数或同类浮点窄化到 `T` 的位宽，目标位宽必须小于源位宽，明确有损，高位丢弃，返回 `T`；整数截断按目标位宽取低位，浮点窄化遵循 IEEE 舍入到最近偶数，超出范围产生无穷或零。
  - `T.bitCast(x)`：同尺寸位模式重解释，支持整数↔整数、整数↔浮点、浮点↔浮点且两侧位宽相同，无检查，返回 `T`。
  - `T.wrap(x)`：仅整数，目标位宽必须小于或等于源位宽，按目标位宽取模截断，不检查，返回 `T`；目标宽于源类型报错。
  - 示例修正：`const r: Result(i64, CastError) = i64.from(x)`。
- **动态语义**：`from` 在运行时或编译期执行范围检查并返回标签结果；`truncate`/`wrap` 直接截断位；`bitCast` 直接重解释寄存器/存储位。
- **ABI/降级**：`from` 降级为范围比较 + `select` 分支返回 `Result`；`truncate` 降级为 `trunc`；`wrap` 降级为 `trunc`/`zext` 组合；`bitCast` 降级为 LLVM `bitcast`。
- **诊断**：
  - `truncate target type must be narrower than source`：`truncate` 目标不窄于源。
  - `wrap target type must not be wider than source`：`wrap` 目标宽于源。
  - `bitCast requires same bit width`：`bitCast` 位宽不一致。
  - `invalid cast source type`：源/目标类型不支持该转换。
- **验收**：
  - 正向：`e2e: run integer conversions`、`e2e: run float conversions`。
  - 负向：`e2e: build errors for milestone 4 interfaces and conversions`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

## 10. 并发：线程、任务、协程与异步

### R-THREAD-001 `std.thread`

- **级别**：必须
- **语法**：无
- **静态语义**：内置 `ThreadError = error{SpawnFailed}`；`std.thread.spawn(worker, args)` 要求 `worker` 为返回 `Result(struct {}, E)` 的函数值，`args` 为与 `worker` 参数逐项匹配的元组（常写 `. { ... }`），返回 `Result(Thread, ThreadError)`；`Thread.join()` 等待线程结束并返回 `Result(struct {}, ThreadError)`，worker 返回值不向 `join` 传播；`Thread.detach()` 分离线程并返回 `struct {}`；没有 `go` 关键字或 `spawn` 语法糖；共享数据使用 `std.sync.Mutex`、`std.sync.Atomic`、`std.sync.Channel` 等显式同步原语。
- **动态语义**：`spawn` 创建 OS 线程并在线程入口调用 worker，成功返回句柄，失败返回 `.err = .SpawnFailed`；`join` 阻塞调用线程直到目标线程结束；`detach` 分离后线程结束时由系统回收资源；对同一线程重复 `join` 行为未定义；worker 成功/失败结果均不改变 `join` 的 `.ok` 语义（`join` 仅报告线程回收结果）。
- **ABI/降级**：经平台线程 API 降级：POSIX 使用 `pthread_create`/`pthread_join`/`pthread_detach`，`pthread_t` 在 32 位目标（`x86`/`arm`/`wasm32`）为 `i32`，64 位目标为 `i64`；Windows 使用对应线程 API；`wasm32`/`freestanding` 目标使用线程/任务/异步/同步/通道时在代码生成阶段报 `not supported on wasm32/freestanding targets`。
- **诊断**：
  - `std.thread.spawn worker must return Result(struct {}, E)`：worker 返回类型不符。
  - `std.thread.spawn arguments must match worker parameters`：实参元组不匹配。
  - `not supported on wasm32/freestanding targets`：不支持目标使用并发原语。
- **验收**：
  - 正向：`e2e: run std.thread spawn and join`。
  - 负向：`e2e: std.iter reductions string time containers and target restrictions`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-THREAD-002 `thread_local` 线程局部存储

- **级别**：必须
- **语法**：
  ```ebnf
  tls_decl = "thread_local" "var" IDENT ":" type_expr "=" expr ;
  ```
- **静态语义**：`thread_local var name: T = expr` 仅允许在顶层声明；`T` 不得为 `struct {}`、`Optional` 载荷、抽象类型或接口类型；每个 OS 线程拥有独立的变量实例，初始化表达式在该线程第一次访问时或线程启动时求值（实现可选，但必须保证每线程首次读取看到完整初始化值）；不允许对 `thread_local` 变量取地址跨线程传递；`thread_local const` 禁止；不得在函数内声明；线程局部变量在进程退出时随线程销毁，不提供全局析构。
- **动态语义**：读写只作用于当前线程的实例；不同线程之间互不可见；子线程不继承父线程的值。
- **ABI/降级**：降级为 LLVM `thread_local` 全局变量（目标支持时使用本地/初始执行 TLS 模型，Windows 使用 `__declspec(thread)`/TLS 等价降级）；初始化函数在线程启动时或首次访问时调用一次。
- **诊断**：
  - `thread_local is only allowed at top level`：非顶层声明。
  - `thread_local requires a var declaration`：修饰 `const` 或非变量。
  - `thread_local variable cannot be struct {}`：非法类型。
- **验收**：
  - 正向：`e2e: thread_local values are per thread`。
  - 负向：`e2e: reject thread_local in function scope`。
- **实现**：`src/lexer.zig`、`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`、`src/packages.zig`
- **状态**：冻结

### R-TASK-001 `std.task` 与统一调度器 `std.runtime`

- **级别**：必须
- **语法**：无
- **静态语义**：内置 `TaskError = error{SpawnFailed}`；`std.runtime` 是统一调度器模块，`std.task` 与 `std.async` 共享同一调度器实例；`std.task.spawn(worker, args)` 要求 `worker` 为函数值且返回 `Result(T, E)`（`T`、`E` 为任意具体类型），`args` 为逐项匹配的元组，返回 `Result(Task(T), TaskError)`；`Task(T).join()` 等待任务完成并返回 `Result(T, TaskError)`，成功时传播 worker 的 ok 载荷 `T`，worker 失败或调度失败返回 `.err = .SpawnFailed`；`Task(T).isDone()` 在同步保护下返回 `bool`；没有 `go`/`async`/`await` 关键字；协程函数是普通函数，runtime 管理用户态栈与调度。
- **动态语义**：`spawn` 创建独立用户态栈的任务并加入统一调度器队列；当前在调度器任务中调用 `join` 时挂起当前任务让出执行权，在调度器外（普通线程）调用时阻塞等待；任务按依赖顺序可并发执行，未规定未约束任务间的执行顺序；`isDone` 在任务完成后返回 `true` 且此后保持 `true`；任务失败状态在 `join` 后可见；`std.async` 的 Future 组合子在同一调度器上执行，二者可混用且不产生互不兼容的线程池。
- **ABI/降级**：任务状态包含用户态栈（映射/分配内存）、入口函数值、参数元组与结果标签；`std.runtime` 提供调度、让出、阻塞唤醒原语；调度器工作线程数量由 runtime 决定；`join`/`isDone` 使用互斥与条件变量或调度器原语同步。
- **诊断**：
  - `std.task.spawn worker must return Result(T, E)`：worker 返回类型不符。
  - `std.task.spawn arguments must match worker parameters`：实参不匹配。
  - `Task.join result type mismatch`：join 期望类型与 worker ok 类型不一致。
- **验收**：
  - 正向：`e2e: unified runtime task spawn join and isDone`（既有断言）。
  - 负向：`e2e: reject invalid task worker signature`（既有断言）。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-CORO-001 `std.coroutine` 栈式协程

- **级别**：必须
- **语法**：无
- **静态语义**：内置 `CoroutineError = error{CreateFailed}`；`std.coroutine.start(worker, args)` 要求 `worker` 为返回 `Result(struct {}, E)` 的函数值，`args` 为逐项匹配元组，返回 `Result(Coroutine, CoroutineError)`；`Coroutine.resume()` 恢复协程执行，直到调用 `std.coroutine.yield()` 或协程完成；`Coroutine.isDone()` 返回 `bool`；`std.coroutine.yield()` 暂停当前协程并切回恢复者；类型名可用于 `Coroutine`/`std.coroutine.Coroutine`/`*std.coroutine.Coroutine` 标注；`Coroutine` 不允许 `undefined` 占位。
- **动态语义**：`start` 分配独立栈并初始化上下文但不执行 worker；首次 `resume` 从入口开始执行直到 `yield` 或返回；`yield` 保存当前上下文并切回上次 `resume` 的调用者；协程返回后 `isDone` 为 `true`，再次 `resume` 不执行 worker 体；多个协程可独立交错调度；协程内可 `start`/`resume` 嵌套协程，`resume` 目标必须恢复调用链正确；`start` 失败返回 `.err = .CreateFailed`。
- **ABI/降级**：按目标平台选择上下文切换后端：Windows 使用 Fiber（`ConvertThreadToFiber`/`CreateFiber`/`SwitchToFiber`）；`x86_64-linux-gnu` 使用 ucontext（`getcontext`/`makecontext`/`swapcontext`）；`x86_64-linux-musl` 使用内嵌 x86_64 汇编（保存/恢复 `rbx`/`rbp`/`r12`-`r15`/`rsp`/`rip`，符号 `klang_ctx_switch`/`klang_ctx_entry`）；`aarch64-linux-musl` 使用内嵌 aarch64 汇编（`x19`-`x30`/`sp`/`d8`-`d15`，256 字节上下文）；`riscv64-linux-musl` 使用内嵌 riscv64 汇编（`s0`-`s11`/`ra`/`sp`/`fs0`-`fs11`）；`x86-linux-musl` 使用内嵌 i386 汇编（`ebx`/`esi`/`edi`/`ebp`/`esp`/`eip`，64 字节上下文）；`arm-linux-musl` 映射为 `arm-linux-musleabihf` 并使用内嵌 ARM 汇编（`r4`-`r11`/`sp`/`lr`/`d8`-`d15`）；`x86_64-macos` 与 `aarch64-macos` 使用内嵌汇编与 Mach-O 符号 `_klang_ctx_switch`/`_klang_ctx_entry`；`wasm32`/`freestanding` 不支持协程。
- **诊断**：
  - `std.coroutine.start worker must return Result(struct {}, E)`：worker 返回类型不符。
  - `std.coroutine.start arguments must match worker parameters`：实参不匹配。
  - `not supported on wasm32/freestanding targets`：不支持目标使用协程。
- **验收**：
  - 正向：`e2e: user-space stackful coroutine`（既有断言）。
  - 负向：`e2e: user-space stackful coroutine`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-ASYNC-001 `std.async` Future 组合子

- **级别**：必须
- **语法**：无
- **静态语义**：内置 `AsyncError = error{AsyncFailed}`；`std.async.Future(T)` 为泛型类型，`T` 不得为 `struct {}`；`std.async.start(worker, args)` 要求 `worker` 返回 `Result(T, E)`、`args` 逐项匹配，返回 `Future(T)`；`std.async.map(fut, f)` 要求 `f: fn(T) U` 且 `U` 非 `struct {}`，失败状态传播；`std.async.andThen(fut, f)` 要求 `f: fn(T) Future(U)`，失败时不调用 `f` 并传播失败；`std.async.join(f1, f2)` 返回 `Future((T1, T2))`，任一失败则失败；`std.async.race(f1, f2)` 要求两 Future 元素类型相同，返回首个成功 Future，均失败则失败；`std.async.run(fut)` 返回 `Result(T, AsyncError)`；`Future(T)` 不允许 `undefined` 占位；没有 `async fn`/`await` 语法变换。
- **动态语义**：`start` 提交 worker 到 R-TASK-001 的统一 `std.runtime` 调度器并立即返回 Future；`run` 阻塞调用者直到 Future 完成并返回结果；`map`/`andThen`/`join`/`race` 各自创建依赖任务在统一调度器上解析输入 Future、计算并写入结果；`race` 取最先成功的分支并取消/忽略其余分支结果；调度器不可用或任务启动失败时 `run` 返回 `.err = .AsyncFailed`；Future 组合子可嵌套并与 `std.task` 互操作。
- **ABI/降级**：Future 状态包含元素类型结果标签/载荷、同步原语与调度器任务句柄；`Future(T)` 具体类型按单态化布局；`@klang.async.resolve` 等内部辅助仅作为降级实现细节，不暴露为语言语法。
- **诊断**：
  - `std.async.Future payload cannot be struct {}`：载荷为空结构体。
  - `std.async.map function must not return struct {}`：`map` 返回空结构体。
  - `std.async.andThen function must return Future(U)`：`andThen` 返回类型不符。
  - `std.async.race futures must have the same element type`：`race` 元素类型不同。
- **验收**：
  - 正向：`e2e: std.async start map andThen join race run`（既有断言）。
  - 负向：`e2e: reject invalid async combinator signatures`（既有断言）。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-SYNC-001 `std.sync` 同步原语

- **级别**：必须
- **语法**：无
- **静态语义**：`std.sync.Mutex`：`std.sync.Mutex.init()` 返回值，实例方法 `lock()`、`unlock()`、`tryLock() (bool)`、`deinit()`；`std.sync.RwLock`：`init()` 返回值，方法 `lockRead()`、`unlockRead()`、`lockWrite()`、`unlockWrite()`、`deinit()`，多读者并发、单写者互斥且写者优先；`std.sync.Condvar`：`init()` 返回值，方法 `wait(mutex)`（接受 `Mutex` 或 `*Mutex`）、`signal()`、`broadcast()`、`deinit()`；`std.sync.Atomic(T)`：`T` 为位宽 ≤128 整数或 `f16`/`f32`/`f64`，`Atomic(T).init(v)` 返回值，方法 `load()`、`store(v) struct {}`、`fetchAdd(v)`、`fetchSub(v)`、`swap(v)`、`fetchAnd(v)`、`fetchOr(v)`、`fetchXor(v)`、`cmpxchg(expected, desired) (bool, T)`，`fetchAnd`/`fetchOr`/`fetchXor` 仅整数；`std.sync.Channel(T)`：`T` 不得为 `struct {}`，`Channel(T).init()` 无界或 `init(capacity)` 有界，方法 `send(v)`、`trySend(v) (bool)`、`receive() Optional(T)`、`tryReceive() Optional(T)`、`close()`、`len() usize`、`isEmpty() bool`、`isClosed() bool`；上述类型支持值与指针接收者（值接收者须为可赋值左值），类型名可用于 `std.sync.X`/`*std.sync.X` 标注。
- **动态语义**：Mutex 加锁阻塞直到可用，`tryLock` 不阻塞失败返回 `false`；RwLock 写者优先；Condvar `wait` 原子释放互斥并阻塞，被唤醒后重新加锁返回；Atomic 所有操作 `seq_cst`，`load`/`fetch*`/`swap` 返回操作前旧值，`cmpxchg` 返回成功标志与旧值，128 位原子经全局自旋锁串行化；Channel 无界入队不阻塞、有界满时 `send` 阻塞等待（关闭后丢弃返回），`trySend` 满或关闭返回 `false`，`receive` 空时阻塞，关闭且空返回 `.none`，`tryReceive` 空立即 `.none`，`close` 广播唤醒所有等待者并禁止新入队，`len`/`isEmpty`/`isClosed` 查询当前状态并保证线程安全。
- **ABI/降级**：Mutex/RwLock/Condvar 通过堆上 `pthread_mutex_t`/`pthread_cond_t` 或 Windows 等价原语实现；Atomic 使用 LLVM 原子指令 `atomicrmw`/`cmpxchg`/原子 `load`/`store`，浮点原子按同宽整数位级转换，128 位整数经全局自旋锁；Channel 使用互斥锁、条件变量与链表队列；`wasm32`/`freestanding` 目标使用上述类型报 `not supported on wasm32/freestanding targets`。
- **诊断**：
  - `Atomic type parameter must be integer or f16/f32/f64`：`Atomic(T)` 类型非法。
  - `fetchAnd/fetchOr/fetchXor require integer type`：浮点原子使用位运算 fetch。
  - `Channel payload cannot be struct {}`：`Channel(T)` 载荷非法。
  - `not supported on wasm32/freestanding targets`：目标限制。
- **验收**：
  - 正向：`e2e: run std.sync Mutex with threads`、`e2e: run std.sync Condvar wait signal and broadcast`。
  - 负向：`sema rejects unsupported Atomic element type`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

## 11. 项目结构、模块与包管理

### R-MOD-001 项目结构、产物与测试发现

- **级别**：必须
- **语法**：
  ```ebnf
  klang_mod = { line } ; (* 语法见 R-PKG-001 *)
  ```
- **静态语义**：项目根目录即模块根，无 `src/` 强制目录；`main.klang` 存在 → 构建可执行文件；`lib.klang` 存在 → 构建库，可与 `main.klang` 共存；可执行产物名默认取模块路径最后一段；测试发现来源为 `*_test.klang`、`test/` 目录下任意 `.klang` 与任意源码文件内嵌的顶层 `test` 块；`klang build` 忽略 `test` 块、`*_test.klang` 与 `test/` 目录，不把它们编译进生产二进制；`klang test` 编译项目全部 `.klang`（排除构建产物目录与 `build.klang`）并运行其 `test` 块；同一模块全部 `.klang` 文件合并为同一模块；`build.klang` 不属于模块源文件；产物目录固定为 `.klang/out/`，可执行项目生成 `<name>.ll`、`<name>.obj`、`<name>.exe`（非 Windows 无 `.exe`）；仅含 `lib.klang` 且无 `main.klang` 时生成 `<name>.ll`、`<name>.obj` 与静态库 `<name>.lib`（Windows）或 `<name>.a`（其他平台），不要求 `main` 函数，`klang run` 仍要求 `main.klang`。
- **动态语义**：`klang test` 以 R-TEST-001 的测试块运行器执行测试：按项目相对路径排序后按文件内声明顺序运行，`--filter`/`--run`/`--list`/`--verbose` 控制筛选与输出，任一测试失败时整体退出码非 0；`klang run` 构建并运行项目可执行文件。
- **ABI/降级**：库产物导出 `pub extern fn` 的 C ABI 符号与 `pub fn` 的内部 klang ABI 符号（见 R-ABI-004），静态库归档使用 `zig ar rcs` 或等价工具。
- **诊断**：
  - `klang.mod not found in current directory`：项目根缺少 `klang.mod`。
  - `main.klang not found in current directory`：`klang run` 缺少入口。
  - `missing main function`：可执行项目缺少 `main`（测试模式忽略 `main`）。
- **验收**：
  - 正向：`e2e: build library from lib.klang`、`e2e: build hello emits ir and artifact`。
  - 负向：`e2e: build missing main.klang`。
- **实现**：`src/driver.zig`、`src/packages.zig`
- **状态**：冻结

### R-MOD-002 模块与文件可见性

- **级别**：必须
- **语法**：无
- **静态语义**：项目根目录即模块根，全部非测试 `.klang` 文件（含子目录文件）属于同一模块；导入单位为文件而非目录，子目录仅作为文件路径的一部分，不再单独构成子包；同模块内也必须在文件顶部显式写 `from self import <file> as <alias>`；`pub` 顶层声明仅对显式 import 了该文件的文件可见，非 `pub` 声明仅定义文件内可见，import 后仍不可见；每个文件拥有独立顶层命名空间，不同文件允许同名 `pub` 声明（通过文件别名区分），同一文件内重名报错；文件别名必须显式书写且作用域为当前文件；文件路径相对模块根、可含 `/` 子目录、不含 `.klang` 扩展名；同模块内与跨模块均检测循环引用；根目录 `test/` 目录、构建产物目录与 `*_test.klang` 仍按 R-MOD-001 处理。
- **动态语义**：无
- **ABI/降级**：多文件模块中声明符号按文件身份改写内部名称 `__f<file_id>$<name>` 避免冲突，`main` 保留原名；单文件编译保持原符号名；静态归属方法/接收者方法保持原有命名，`extern` 函数符号保持原名；同模块多文件合并后统一生成模块化 IR。因此源码级跨文件调用必须经 `from self import ... as ...` 由编译器改写，不能依赖多文件模块的未改写 `pub fn` 符号名；库需要稳定 C ABI 导出时应使用 `pub extern fn` 或单文件模块。
- **诊断**：
  - `file '<file>.klang' not found in module '<module>'`：目标文件不存在。
  - `file '<file>.klang' not found in module '<module>'; dependency cache uses the removed 'src/' layout, re-fetch it with 'klang get' or move files to the version root`：目标文件仅存在于旧版 `src/` 缓存布局。
  - `file '<file>' cannot import itself`：文件导入自身。
  - `import alias '<alias>' is already used`：同一文件重复文件别名。
  - `import alias '<alias>' conflicts with pub declaration in <file>`：文件别名与同模块 `pub` 声明同名（`pub extern fn` 也计入）。
  - `module alias '<alias>' cannot access members directly; import a file with 'from <alias> import <file> as <alias>'`：用模块别名直接访问成员。
  - `unknown declaration '<alias>.<name>'`：导入文件中不存在该声明。
  - `circular import dependency: a.klang -> b.klang -> a.klang`：同模块文件循环。
- **验收**：
  - 正向：`e2e: same-module explicit from-import and alias constraints`、`e2e: run subpackage imports and pub declarations`、`e2e: same-module files may share pub declaration names`、`e2e: pub extern fn participates in module pub declaration conflicts`。
  - 负向：`e2e: build errors for subpackage private declarations`、`e2e: same-module explicit from-import and alias constraints`、`e2e: module alias cannot access members directly`、`e2e: legacy src cache layout migration hint`。
- **实现**：`src/packages.zig`、`src/driver.zig`
- **状态**：冻结

### R-PKG-001 `klang.mod` 文法与校验

- **级别**：必须
- **语法**：
  ```ebnf
  klang_mod   = { mod_line } ;
  mod_line    = "module" module_path
              | "version" version
              | "require" require_entry
              | "require" "(" { require_entry } ")" ;
  require_entry = module_path version_range [ "as" IDENT ] [ "git" url [ "ref" ref ] ] ;
  version_range = "^" version | "~" version | ( ">=" | ">" | "<=" | "<" ) version
                | version "." "x" | version "." version "." "x" | "*" | version ;
  ```
- **静态语义**：`klang.mod` 只有 `module`、`version`、`require` 三种指令，无 `alias` 块（出现 `alias` 即报错）；`module` 是模块逻辑名，全局唯一，必须与仓库地址一致，路径不得含空段或 `.`/`..` 段；`version` 是本模块版本；`require` 列出直接第三方依赖，不得要求编译器锁定标准库保留模块名（`std`、`klang_std`、`github.com/xinshenglife/klang_std`）；模块别名只在 `require` 行的 `as <alias>` 中定义，单一来源；同一模块第一次出现为默认版本且不得写 `as`，第二次及以后必须写 `as <alias>`，否则报错；模块别名在项目内唯一、不得与目标模块逻辑名最后一段冲突、不得是语言关键字（含词法关键字 `test` 与上下文关键字 `from`）或 `self`、只对当前项目有效不传播给依赖方；require 条目记录行号，别名规则/重复条目/条目内语法诊断使用对应 `require` 行号；行注释仅识别行首或空白后的 `//`，保留 URL 中的 `://`；未知指令、重复 `module`/`version`、非法模块路径/别名/版本格式均报错；`require` 支持单行与块形式；`git <url> [ref <ref>]` 指定 Git 源。
- **动态语义**：无
- **ABI/降级**：无
- **诊断**：
  - `'alias' blocks are not supported in klang.mod; use 'require <module> <version> as <alias>'`：出现已移除的 alias 块。
  - `first require for a module must not use 'as alias'`：首次 require 写了 as。
  - `second require for a module must use 'as alias'`：同模块后续 require 未写 as。
  - `alias must differ from module path last segment`：模块别名与最后一段冲突。
  - `duplicate alias name`：模块别名重复。
  - `module alias cannot be a keyword` / `module alias cannot be 'self'`：非法模块别名（`from`/`test` 也按关键字拒绝）。
  - `unsupported klang.mod directive (supported: module, version, require)`：未知指令。
  - `module '<name>' is provided by the compiler-locked std snapshot and cannot be required from KLANG_PATH`：`require` 或 `klang get` 试图从 `KLANG_PATH` 获取标准库保留模块。
- **验收**：
  - 正向：`parse klang.mod require module aliases`、`render klang.mod roundtrip`、`compiler-locked std snapshot manifest and reserved require rejection`。
  - 负向：`reject invalid klang.mod dependency declarations`、`e2e: same-module explicit from-import and alias constraints`、`e2e: compiler-locked std snapshot and KLANG_PATH isolation`。
- **实现**：`src/mod.zig`、`src/driver.zig`、`src/stdlib.zig`
- **状态**：冻结

### R-PKG-002 `klang.lock` 与缓存

- **级别**：必须
- **语法**：
  ```ebnf
  lock_file = "version" "1" { "module" module_path version } { "require" "(" { lock_entry } ")" } ;
  lock_entry = module_path version "h1:" hex_hash ;
  ```
- **静态语义**：`klang.lock` 由工具链自动生成，不手写；记录「模块逻辑名 + 版本 + 文件集合 SHA-256 哈希」（`h1:` 前缀），不记录模块别名；构建时校验哈希，不匹配即失败；锁文件提交到版本库；`klang get` 无参数校验本地缓存并重写锁文件；`klang.mod` 依赖变更后锁文件刷新。`klang_path` 默认 `~/.klang`，**仅用于第三方依赖缓存**，缓存布局 `${KLANG_PATH}/pkg/mod/<module>/<version>/`，每个版本独立目录互不覆盖，同一模块多个版本可共存；编译器发布时固化的标准库快照 `github.com/xinshenglife/klang_std@v1.0.0` 不属于第三方缓存，不写入项目 `klang.lock`，也不从 `${KLANG_PATH}` 解析；缓存源码根即版本目录本身（不再支持 `src/` 优先），文件相对路径与模块内 import 路径一致（如 `client.klang`、`net/tcp.klang`）；内容哈希校验通过后才写入缓存。
- **动态语义**：构建/运行时读取锁文件选择精确版本；哈希不符报告校验失败并终止；缓存缺失且离线时报 `missing package '<module>@<version>' in klang_path`。
- **ABI/降级**：哈希计算覆盖依赖版本目录内全部文件（相对路径与内容，按确定性顺序），具体清单格式由 `src/lock.zig` 定义并在所有平台一致。
- **诊断**：
  - `hash mismatch for package '<module>@<version>' in klang.lock; run 'klang get' to refresh klang.lock and the cache (legacy 'src/' cache layout must be refetched)`：锁文件哈希与缓存内容不符，同时提示升级旧缓存布局。
  - `missing package '<module>@<version>' in klang_path`：离线缓存缺失。
- **验收**：
  - 正向：`e2e: external dependency cache import and lock`、`e2e: list expands dependency tree with aliases and deduplicates cycles`。
  - 负向：`e2e: external dependency cache import and lock`（哈希失配）、`e2e: legacy src cache layout migration hint`（旧 `src/` 布局）。
- **实现**：`src/lock.zig`、`src/driver.zig`
- **状态**：冻结

### R-PKG-003 注册表、签名与版本求解

- **级别**：必须
- **语法**：无
- **静态语义**：设置 `KLANG_REGISTRY=<base_url>` 后启用网络依赖能力：包地址 `<base_url>/mod/<module>/@v/<version>.klpkg`（格式为 `KLANGPKG1`，包含文件数、逐项路径长度/内容长度与内容）；签名地址 `<base_url>/mod/<module>/@v/<version>.sig`（Ed25519 十六进制签名），使用 `KLANG_REGISTRY_PUBKEY`（64 位十六进制公钥）校验，校验通过且 `klang.mod` 的模块/版本匹配后才写入缓存；版本列表地址 `<base_url>/mod/<module>/versions`，必须同时获取 `<base_url>/mod/<module>/versions.sig` 并用同一公钥校验，缺失公钥或校验失败报错且不解析；版本范围选择：单范围取最高匹配（离线优先锁文件）；精确版本与范围共同存在且精确版本满足全部约束时采用精确版本；多个范围约束取满足全部约束的最低版本；无共同版本时精确冲突报 `dependency conflict for '<module>': '<v1>' and '<v2>'`，范围冲突报 `dependency conflict for '<module>': no version satisfies ...`；求解结果变化时重启依赖加载直到稳定；根项目显式 `require` 的多版本隔离不受影响；缺失的直接依赖可并发下载（每依赖独立线程），失败或签名/包格式/manifest 校验失败报错且不写缓存；`git <url> [ref <ref>]` 依赖使用 `git clone --depth 1 --recurse-submodules --shallow-submodules` 拉取，指定 ref 检出失败时 `git fetch --depth 1 origin <ref>` 后重试，随后递归移除缓存目录中全部 `.git` 元数据。
- **动态语义**：无网络或缺少 `KLANG_REGISTRY`/`KLANG_REGISTRY_PUBKEY` 时不会静默降级；离线模式仅使用已有缓存与锁文件。
- **ABI/降级**：Ed25519 校验使用标准算法，公钥/签名十六进制解码失败报校验错误；包内路径不得越出缓存目录。
- **诊断**：
  - `signature verification failed for versions list of '<module>'`：版本列表签名校验失败。
  - `package signature verification failed for '<module>@<version>'`：包签名失败。
  - `dependency conflict for '<module>': ...`：版本冲突。
- **验收**：
  - 正向：`e2e: transitive dependency version ranges`（既有断言）。
  - 负向：`e2e: registry downloads with semver ranges, signatures, and concurrency`。
- **实现**：`src/registry.zig`、`src/semver.zig`、`src/driver.zig`
- **状态**：冻结

### R-IMPORT-001 `import` 语法与解析顺序

- **级别**：必须
- **语法**：
  ```ebnf
  import_line = "from" module_ref "import" file_path "as" IDENT ;
  module_ref  = "self" | module_alias | module_path ;
  file_path   = segment { "/" segment } ;
  ```
- **静态语义**：import 语法唯一为 `from <模块> import <文件> as <文件别名>`，每行一条、不支持分组、旧 `import "path"` 与 `import (...)` 语法彻底移除并报错；`from` 与 `self` 是上下文关键字（仅在语句开头的 from-import 上下文识别，`T.from`/`Interface.from` 与 `self` 参数不受影响），`as`、`import` 为词法关键字；`<模块>` 三选一：`self` 表示当前模块；`klang.mod` `require ... as` 定义的模块别名解析为「模块逻辑名 + 版本」；否则视为完整模块逻辑名并取 `require` 默认版本；`<文件>` 是相对模块根/缓存版本目录根的文件路径，可含 `/` 子目录，不含 `.klang` 扩展名，支持关键字段（含独立路径段 `as`、`import`）与数字开头段；模块/文件路径内的 token 必须无空白相邻，`github . com`、`net /http` 等含空白路径报错；路径只允许 ASCII 字母/数字/`_`/`-`/`.`/`/`，且各段不得为空、不得为 `.` 或 `..`（`./`、`../`、`//`、首尾 `/` 均拒绝）；`as <文件别名>` 必写，作为文件内本地访问名；访问成员统一写 `文件别名.<pub声明>`（模块别名不直接访问成员，无 `别名.文件stem.声明` 形式）；文件别名不能重复、不能与同模块任一声明为 `pub` 的顶层声明（含 `pub extern fn`）同名、不能是关键字或 `self`、也不能是上下文关键字 `from`；跨模块解析位置为 `$KLANG_PATH/pkg/mod/<模块逻辑名>/<版本>/<文件路径>.klang`；缓存缺失触发 `klang get` 并校验 `klang.lock` 哈希；不同版本类型不互通（类型系统带版本身份），跨版本传递值必须显式转换或通过适配接口。
- **动态语义**：无
- **ABI/降级**：多文件模块内声明按文件身份改写内部名称（不同版本天然隔离），单文件编译保留原名；import 仅改写引用，不改变被导入文件的 `pub`/非 `pub` 可见性。
- **诊断**：
  - `'import' declarations were replaced by 'from <module> import <file> as <alias>'`：旧 import 语法。
  - `expected 'import' in from-import declaration` / `expected 'as <alias>' in from-import declaration`：缺少 `import`/`as`（也覆盖路径内出现空白或 `//` 被当作行注释的情形）。
  - `import file path must not include the '.klang' extension`：文件路径含扩展名。
  - `invalid module path '<path>' in from-import declaration` / `invalid import file path '<path>'; use a clean relative path without '.', '..' or empty segments`：路径字符或路径段非法。
  - `unexpected tokens after from-import declaration (one import per line)`：同一行 import 后有多余 token 或第二个 import。
  - `import alias cannot be 'self'` / `import alias cannot be 'from'`：文件别名为保留/上下文关键字。
  - `unknown module '<m>'`：模块既非 `self`、非模块别名、也非已要求的完整逻辑名。
  - `module '<m>' has no default version; import it via its alias`：只有别名版本。
  - `file '<file>.klang' not found in module '<module>'`：文件不存在；旧 `src/` 布局缓存额外提示 `dependency cache uses the removed 'src/' layout, re-fetch it with 'klang get' or move files to the version root`。
  - `module alias '<alias>' cannot access members directly; import a file with 'from <alias> import <file> as <alias>'`：用模块别名访问成员或类型。
  - `unknown declaration '<alias>.<name>'`：声明不存在。
  - `function '<name>' is private to its file` / `type '<name>' is private to its file`：导入文件私有声明。
- **验收**：
  - 正向：`e2e: import paths allow keyword and digit segments`、`e2e: multi-version imports isolate types at compile time`、`e2e: external dependency aliases multi-version and transitive`、`e2e: from-import path and alias validation`、`e2e: dependency modules cannot see root module aliases`。
  - 负向：`parse import paths with keyword and digit segments`、`e2e: build errors for subpackage import resolution`、`e2e: module alias cannot access members directly`、`e2e: fmt diagnoses malformed from-import lines`。
- **实现**：`src/lexer.zig`、`src/parser.zig`、`src/packages.zig`、`src/driver.zig`
- **状态**：冻结

### R-IMPORT-002 循环依赖禁止

- **级别**：禁止
- **语法**：无
- **静态语义**：同模块内文件通过 `from self import ...` 显式依赖，文件级依赖图不得出现直接或间接环，否则报 `circular import dependency` 并给出 `a.klang -> b.klang -> a.klang` 路径；跨模块依赖图（A 依赖 B）不得出现直接或间接环，否则报 `circular module dependency` 并给出 `A -> B -> A` 路径；当同一模块逻辑名在依赖图中加载了多个版本时，循环路径标签带 `@<version>`（如 `A@v1.0.0 -> B -> A@v1.0.0`），唯一版本时保持 `A -> B -> A`；检测在编译期进行，不等到运行时。
- **动态语义**：无
- **ABI/降级**：无
- **诊断**：
  - `circular import dependency: <file> -> <file> -> <file>`：同模块文件循环。
  - `circular module dependency: <module> -> <module> -> <module>`：跨模块循环。
- **验收**：
  - 正向：`e2e: build errors for subpackage import resolution`（同模块文件循环断言）。
  - 负向：`e2e: cross-module circular dependency diagnostic`、`e2e: versioned module cycle diagnostic`（多版本 `@version` 标签）。
- **实现**：`src/packages.zig`
- **状态**：冻结

## 12. 构建系统与工具链

### R-BUILD-001 默认约定构建与构建参数

- **级别**：必须
- **语法**：
  ```ebnf
  cli_build = "klang" ( "build" | "run" | "test" ) { build_flag } ;
  build_flag = "-Doptimize=" ( "Debug" | "ReleaseSafe" | "ReleaseFast" | "ReleaseSmall" )
             | "-Dtarget=" target_triple
             | "-Dlto" | "-Dlto=" ( "true" | "false" ) ;
  target_triple = arch "-" os [ "-" abi ] ;
  arch = "x86_64" | "x86" | "aarch64" | "arm" | "riscv64" | "wasm32" ;
  os = "linux" | "windows" | "macos" | "freestanding" ;
  abi = "gnu" | "musl" | "none" | "msvc" ;
  ```
- **静态语义**：默认按约定构建，不需要 `build.klang`；`-Doptimize` 默认 `Debug`，分别使用 LLVM codegen 级别 0/2/3/2 与 pass 串 `mem2reg,instcombine<no-verify-fixpoint>,simplifycfg`/`default<O2>`/`default<O3>`/`default<O2>`；`-Dtarget` 支持上述架构/OS/ABI 组合，显式目标通过 LLVM-C 初始化 X86/AArch64/ARM/RISCV/WebAssembly 目标并用 `zig cc -target <target>` 链接；`-Dlto` 启用 LTO：非 `pub` 非 `extern` 函数生成 `internal` 链接，使用 `default<O2>,globaldce` 或 `default<O3>,globaldce` 删除未使用函数并写出 `.klang/out/<name>.bc`；非法优化/目标/LTO 值报错；`build`/`run`/`test` 在 `.klang/out/<name>.cache` 记录源文件内容、依赖模块、产物名、优化级别、目标、LTO 开关与链接库内容/路径的 SHA-256 指纹；产物齐全且指纹一致时跳过解析、语义检查、代码生成与链接（`klang run` 仍运行已构建可执行文件），任一输入变化或产物缺失时重建；`arm-linux-musl` 映射为 `arm-linux-musleabihf`；`Klang` 读取环境变量 `LLVM_LIB_DIR`/`LLVM_C_LIB` 用于链接 LLVM-C。
- **动态语义**：构建失败退出码非零且不写部分产物为成功状态；运行退出码传给调用方；`klang test` 全部测试文件通过退出码 0，任一失败非零。
- **ABI/降级**：链接由 `zig cc` 完成；Windows 额外复制/安装 `LLVM-C.dll` 到可执行目录；目标平台 ABI 由 `src/llvm_c.zig` 与 `src/driver.zig` 配置。
- **诊断**：
  - `invalid optimize mode '<mode>'`：非法优化级别。
  - `unknown target '<triple>'`：非法/未知目标。
  - `invalid lto value '<value>'`：非法 LTO 值。
- **验收**：
  - 正向：`e2e: build optimize modes and cross target`、`e2e: incremental compilation and LTO`。
  - 负向：`e2e: build optimize modes and cross target`。
- **实现**：`src/driver.zig`、`src/llvm_c.zig`、`src/main.zig`
- **状态**：冻结

### R-BUILD-002 可选 `build.klang` 与 `std.Build`

- **级别**：必须
- **语法**：
  ```ebnf
  build_file = { build_item } ;
  build_fn   = "pub" "fn" "build" "(" "b" ":" "*" "std" "." "Build" ")" "struct" "{}" block ;
  ```
- **静态语义**：`build.klang` 仅在需要多目标、C 互操作、代码生成、资源打包、自定义链接等复杂场景使用；存在时 `klang build`/`klang run` 优先执行其中的 `pub fn build(b: *std.Build) struct {}`（函数允许执行到末尾隐式返回 `.{}`）；`build.klang` 是普通 klang 代码（变量声明遵守显式类型标注规则，如 `const target: std.Build.Target = b.standardTargetOptions(.{})`），由工具链作为宿主程序编译运行，不纳入模块源文件，不引入新 DSL；本版本冻结的 `std.Build` API 表面为：`std.Build.Target`（`triple: str` 目标描述类型）、`std.Build.Artifact`（`name`/`root_source_file`/`target` 构建产物句柄）、`b.standardTargetOptions(.{})` 返回遵循 `-Dtarget` 或宿主默认 target triple 的 `std.Build.Target`、`b.addExecutable(.{ .name: str, .root_source_file: str, .target: std.Build.Target })` 返回 `std.Build.Artifact`、`b.installArtifact(artifact: std.Build.Artifact) struct {}` 将产物安装到 `.klang/out/<name>.*`、`b.linkLib(path: str) struct {}` 追加一个 C 静态库链接路径（本版本 C 互操作扩展）；`std.Build` 模块由编译器预置供 `build.klang` 使用；`build` 函数缺失、签名不符、未知方法、非法产物名/重复产物名、安装未知产物、注册可执行产物却未调用 `installArtifact`、产物根源文件缺失或脚本运行失败均报错；`build.klang` 编译运行失败或非零退出使构建失败；旧用户级 stdout 指令协议（`name`/`optimize`/`target`/`extra-exe`/`link-lib`）在规范中废弃，编译器内部以受控 `@klang-build` 行在构建脚本与驱动之间传递注册结果，普通 stdout 调试输出被忽略。
- **动态语义**：`klang build`/`klang run` 将 `build.klang` 编译为宿主可执行程序并以 `argv[1] = <target triple>`（CLI `-Dtarget` 或宿主默认目标）运行，运行期 `b` 指向构建上下文，`standardTargetOptions(.{})` 读取该 triple；`addExecutable` 注册产物描述；`installArtifact` 将对应产物加入安装步骤；`linkLib` 记录静态库路径并传给链接器；运行结束后按安装表逐个生成产物（其它可执行产物的根源文件及非 `main` 根时的 `main.klang` 不参与当前产物）；CLI `-Dtarget` 未指定且产物 target 非宿主 triple 时采用产物 target；若未调用任何构建 API，则按约定回退默认构建或报错不得静默成功；已注册可执行产物但未安装任何产物报错。
- **ABI/降级**：`std.Build` 与构建上下文由编译器提供宿主模块（`__klang.build` 及目标/产物/选项结构体），构建脚本入口包装 `main(argc, argv)` 将 target triple 存入编译器内部全局后调用 `@build`；注册结果经内部 stdout `@klang-build` 行回传驱动解析；生成的产物仍写入 `.klang/out/` 并遵守 R-BUILD-001 的缓存指纹规则。
- **诊断**：
  - `build.klang requires 'pub fn build(b: *std.Build) struct {}'`：缺少合法 build 函数。
  - `'std.Build' has no method '<name>' (supported: standardTargetOptions, addExecutable, installArtifact, linkLib)`：未知构建 API。
  - `'std.Build.<method>' expects 1 argument, found <n>`：构建 API 实参数量不符。
  - `build.klang: invalid artifact name '<name>'`：产物名非法（仅字母/数字/`_`/`-`）。
  - `build.klang: duplicate artifact name '<name>'`：重复注册同名可执行产物。
  - `build.klang: installArtifact called for unknown artifact '<name>'`：安装未注册产物。
  - `build.klang registered executables but did not call b.installArtifact`：注册可执行产物但未安装任何产物。
  - `build.klang: executable '<name>' root source file '<root>' not found`：产物根源文件缺失。
  - `build.klang line <n>: 'linkLib' path must not contain spaces`：`linkLib` 路径含空白。
  - `build.klang failed with exit code <n>`：构建脚本失败。
- **验收**：
  - 正向：`e2e: build.klang uses std.Build api`、`e2e: build.klang directives and extra executables`、`e2e: extern functions, inline asm, and static library consumption`、`e2e: C ABI structs extern function values and asm operands`。
  - 负向：`e2e: reject invalid build.klang signature`、`e2e: reject duplicate and uninstalled build artifacts`（含未知方法、缺失根文件、非法产物名与未定义标识符断言）。
- **实现**：`src/driver.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-CLI-001 工具链命令契约

- **级别**：必须
- **语法**：
  ```ebnf
  cli = "klang" ( "build" | "run" | "test" | "fmt" | "vet" | "get" | "mod"
                | "doc" | "version" | "std" | "list" ) { arg } ;
  ```
- **静态语义**：`klang build` 构建当前项目并输出 `.klang/out/` 产物；`klang run` 构建并运行可执行文件；`klang test` 发现并运行全部 `test` 块，支持 `--filter <text>`（名称包含子串）、`--run <name>`（精确名称）、`--list`（仅列出不编译运行）、`--verbose`（每个测试前打印开始行）与构建参数 `-Doptimize`/`-Dtarget`/`--release`；`klang fmt` 格式化，`-d` 显示差异、`-w` 写回；`klang vet` 对当前项目（含依赖）执行解析与语义检查但不写产物；`klang get` 无参数校验本地缓存并重写锁文件，`klang get <module>@<version> [as <alias>]` 拉取/校验指定版本并更新 `klang.mod` 与 `klang.lock`（新模块首次 require 不得直接写 `as`，报错附带先默认版本再 `as <alias>` 的帮助提示）；`klang mod tidy` 清理未使用 `require`，规范化重写 `klang.mod`，解析版本范围并刷新现有依赖缓存与 `klang.lock`，不自动添加源码中缺失的 `require`（缺失依赖由 `klang get` 添加）；`klang mod download` 预下载 `klang.mod`/`klang.lock` 中全部依赖到缓存（配置 `KLANG_REGISTRY` 时可联网，未配置时仅校验本地缓存并报缺失）；`klang doc [pkg]` 无参数时按 `file <相对路径>` 分组输出当前项目全部文件的声明签名；带参数时依赖包只接受根 `klang.mod` 的完整模块逻辑名或 `require ... as` 模块别名（不再接受逻辑名最后一段简写），同模块按文件路径（相对模块根、不含 `.klang`，如 `net/tcp`）输出该文件声明，输出按文件分组；`klang version` 输出版本信息；`klang std` 输出编译器锁定标准库快照的模块逻辑名、版本与内容哈希（`module <path>` / `version <version>` / `hash h1:<hex>` 三行）；`klang list` 输出模块版本与递归依赖树，逐层缩进并保留 `require ... as` 别名映射，已展开的 `module@version` 与循环依赖只打印不重复展开，缓存缺少依赖 `klang.mod` 时停止该分支展开；未知命令报 `unknown command '<cmd>'`；`klang.mod` 缺失报 `error: klang.mod not found in current directory`；CLI 错误输出到 stderr 并以非零退出。
- **动态语义**：命令按上述行为执行并以退出码 0 表示成功、非零表示失败；`klang vet` 不修改磁盘；`klang fmt` 无 `-w` 时不修改文件，`-d` 输出 unified diff 风格差异，`-w` 原子写回；`klang get <module>@<version>` 在本地缓存基本命中时不联网，缺失时按 R-PKG-003 拉取；`klang doc` 输出声明签名（函数、结构体、接口、错误集、常量）；`klang list` 递归读取 `$KLANG_PATH/pkg/mod/<module>/<version>/klang.mod` 展开依赖树。
- **ABI/降级**：无
- **诊断**：
  - `unknown command '<cmd>'`：未知子命令。
  - `klang.mod not found in current directory`：缺少清单。
  - `first require for module '<module>' must not use 'as alias'; add the first version without 'as', then add additional versions with 'as <alias>'`：`klang get ... as` 首次引入模块时给出帮助提示。
  - `package or file '<name>' not found`：`klang doc` 未匹配依赖完整逻辑名/别名或同模块文件路径（逻辑名最后一段简写不再匹配）。
  - `unknown test flag '<arg>'` / `--filter requires a value` / `--run requires a value` / `duplicate flag '--filter'` / `duplicate flag '--run'` / `--filter and --run cannot be used together`：`klang test` 参数错误（退出码 2）。
  - `test '<name>' not found`：`--run` 未匹配任何测试（退出码 1）。
  - `duplicate test name '<name>'`：跨项目重复测试名（附文件、行、列）。
- **验收**：
  - 正向：`e2e: version`、`e2e: compiler-locked std snapshot and KLANG_PATH isolation`、`e2e: doc command prints declarations`、`e2e: doc lists files and resolves dependencies only by full name or alias`、`e2e: list expands dependency tree with aliases and deduplicates cycles`、`e2e: get first require alias hint`、`e2e: mod tidy removes unused dependencies`、`e2e: list vet and mod download commands`、`e2e: registry downloads with semver ranges, signatures, and concurrency`。
  - 负向：`e2e: unknown command`。
- **实现**：`src/main.zig`、`src/driver.zig`（`klang mod download` 复用依赖预取流程，配置 `KLANG_REGISTRY` 时联网下载缺失依赖并更新 `klang.lock`，未配置时校验本地缓存）
- **状态**：冻结

### R-FMT-001 `klang fmt` 格式化规则

- **级别**：必须
- **语法**：无
- **静态语义**：输出唯一标准格式；缩进 4 空格；左花括号不换行；运算符两侧空格；逗号后空格；最大行宽 100 列，超宽表达式/参数列表/复合字面量/链式调用必须按确定性规则折行（优先在顶层逗号、二元运算符后折行，续行缩进 4 空格，无法在不切分 token 的情况下满足时允许超过 100 列但不得引入/删除语义）；无分号；from-import 每行一条并规范化为 `from <模块> import <文件> as <别名>`（不分组、不排序、模块与文件路径内无空格）；不接受任何风格选项；`klang fmt -d` 显示差异，`klang fmt -w` 写回；格式化必须幂等（`fmt(fmt(x)) == fmt(x)`）。
- **动态语义**：`klang fmt -w` 原地重写文件并保持换行/文件权限语义；`-d` 对已格式化文件无输出且退出码 0；存在差异时输出差异并以约定退出码报告。
- **ABI/降级**：无
- **诊断**：
  - `format diff requires canonical form`：内部格式化失败。
  - `invalid from-import declaration; expected 'from <module> import <file> as <alias>'`：看似 from-import 但不完整/非法的行（缺 `as`/别名、路径内空白、非法路径段、文件别名 `self`/`from` 等）返回格式化诊断，不再按普通 token 排版。
- **验收**：
  - 正向：`format from-import lines idempotent`（既有单元测试，含 `as`/`import`/数字开头路径段）、`format wraps lines to 100 columns idempotently`、`e2e: fmt wraps long lines to 100 columns idempotently`、`e2e: fmt subpackage imports idempotent and runnable`。
  - 负向：`e2e: fmt diff mode`、`e2e: fmt diagnoses malformed from-import lines`。
- **实现**：`src/fmt.zig`（100 列折行：格式化后处理扫描外层字符串/注释外的顶层与嵌套逗号/二元运算符候选，优先顶层且不超宽的靠后候选，续行缩进为原行前导空格 + 4 空格，跳过 from-import、注释与无法切分 token 的行，递归切分并保持幂等）
- **状态**：冻结

### R-DIAG-001 诊断格式与退出码

- **级别**：必须
- **语法**：无
- **静态语义**：编译期文件级诊断输出格式为 `<path>:<line>:<col>: error: <message>`；命令行/工具链级诊断输出 `error: <message>`；构建失败时 stdout 为空（除非命令本身输出文档/列表），stderr 含诊断；编译/构建错误退出码为 1；`klang run` 子进程非零退出时整体非零；运行时失败路径按规则输出 `error: <message>` 并以退出码 1 结束；所有错误消息必须为英文原文模式（与各规则“诊断”字段一致）；禁止静默忽略错误或把失败报告为成功。
- **动态语义**：诊断按发生顺序写出，遇到致命错误终止后续阶段。
- **ABI/降级**：无
- **诊断**：见各规则字段。
- **验收**：
  - 正向：`e2e: type error reports location`。
  - 负向：`e2e: build errors for milestone 3 semantics`。
- **实现**：`src/sema.zig`、`src/driver.zig`、`src/main.zig`
- **状态**：冻结

## 13. ABI、LLVM 降级与目标平台

### R-ABI-001 基本数据布局与对齐

- **级别**：必须
- **语法**：无
- **静态语义**：所有布局以目标平台数据布局为准；基础类型大小/对齐为：`bool` 1/1，`iN`/`uN` 位宽向上取整到字节（`i8` 1、`i16` 2、`i32` 4、`i64` 8、`i128` 16，`uN` 同宽），按目标自然对齐；`f16`/`f32`/`f64`/`f128` 为 2/4/8/16 字节 IEEE 754；`usize`=`u64`（8 字节）、`isize`=`i64`（8 字节）；指针大小为目标指针宽度（32 位目标 4 字节、64 位目标 8 字节），对齐同指针大小；切片与字符串（`str`）表示 `{ptr, i64}`，按目标自然布局；`struct {}` 大小 0、对齐 1；错误集值 `i32` 大小 4、对齐 4。
- **动态语义**：无
- **ABI/降级**：上述类型直接映射 LLVM 基础类型（`i1`/`iN`/`half`/`float`/`double`/`fp128`/`ptr`）；内存存储中的 `bool` 占 1 字节；`usize`/`isize` 在所有目标上均为 64 位（与指针宽度解耦，切片长度字段始终 `i64`）。
- **诊断**：
  - `target pointer width conflicts with fixed usize size`：内部一致性检查失败。
- **验收**：
  - 正向：`e2e: build emits struct slice and result IR`。
  - 负向：`e2e: build optimize modes and cross target`。
- **实现**：`src/codegen.zig`、`src/llvm_c.zig`
- **状态**：冻结

### R-ABI-002 聚合类型布局

- **级别**：必须
- **语法**：无
- **静态语义**：命名结构体与元组均为按声明顺序的字段序列，不重排；每个字段偏移为 `alignUp(prev_end, align(field))`，结构体大小 `alignUp(last_end, max_field_align)`；空结构体/零字段结构体大小 0、对齐 1；数组 `[N]T` 元素连续，元素步长 `alignUp(size(T), align(T))`，数组对齐 `align(T)`，大小 `N * stride`（`N=0` 大小 0）；`enum` 布局等于其底层整数类型（R-TYPE-009）；无标签 `union` 字段共享偏移 0，大小 `alignUp(max(字段大小), 最大对齐)`（R-TYPE-010）；`union(enum)` 布局为标签在偏移 0、载荷区按最大载荷对齐偏移（R-TYPE-011）；嵌套聚合递归应用本规则；C ABI `extern` 结构体使用同一规则，且字段顺序、对齐与大小必须与目标平台 C 编译器布局一致。
- **动态语义**：值复制按结构体字节大小与对齐进行（可由 LLVM 聚合 load/store 完成）。
- **ABI/降级**：命名结构体降级为 `%struct.<Name> = type { F0, F1, ... }`；元组降级为等价匿名/字面结构体；数组降级为 `[N x T]`；填充由 LLVM 按目标数据布局自然产生；跨模块同名结构体必须得到相同字段顺序与类型。
- **诊断**：
  - `struct layout is not C compatible`：`extern` 结构体含不兼容字段时报告。
- **验收**：
  - 正向：`e2e: C ABI structs extern function values and asm operands`、`e2e: run struct fields methods and value semantics`。
  - 负向：`e2e: C ABI structs extern function values and asm operands`（既有断言，覆盖布局检查）。
- **实现**：`src/codegen.zig`、`src/llvm_c.zig`
- **状态**：冻结

### R-ABI-003 标记联合、接口与函数值布局

- **级别**：必须
- **语法**：无
- **静态语义**：`Result(T, E)` 布局 `{ i8 tag, ok_slot, err_slot }`，`tag` 0=ok、1=err，空载荷位为 `i8`，偏移规则见 R-ERR-003；`Optional(T)` 布局 `{ i8 tag, payload_slot }`，`tag` 0=none、1=some，偏移见 R-OPT-001；接口值布局 `{ptr data, ptr vtable}`，vtable 为按接口方法声明顺序排列的纯指针字段结构体；函数值布局 `{ptr code, ptr env}`；`std.mem.Allocator` 布局 `{ptr ctx, ptr alloc_fn, ptr free_fn, ptr realloc_fn}`；`std.async.Future(T)`/`std.task.Task(T)` 等标准库抽象类型布局由具体实现定义，但不得暴露为语言语法，且跨模块布局必须一致。
- **动态语义**：无
- **ABI/降级**：`Result`/`Optional` 聚合返回遵循目标 C ABI，超过目标寄存器返回能力时由 LLVM 以隐式 `sret` 指针参数返回，调用方分配返回槽；接口值、函数值、Allocator 按值传递/返回同样遵循目标 C ABI；所有标记联合的 tag 位于偏移 0。
- **诊断**：
  - `aggregate return layout mismatch`：跨模块布局校验失败（内部诊断）。
- **验收**：
  - 正向：`e2e: internal klang function ABI across modules`、`e2e: C ABI structs extern function values and asm operands`。
  - 负向：`e2e: internal klang function ABI across modules`（跨模块接口布局稳定性）。
- **实现**：`src/codegen.zig`、`src/llvm_c.zig`
- **状态**：冻结

### R-ABI-004 函数调用约定、C 互操作与内部 klang ABI

- **级别**：必须
- **语法**：
  ```ebnf
  extern_decl   = [ "pub" ] "extern" "fn" IDENT "(" [ param_list ] ")" [ type_expr ] ;
  extern_export = [ "pub" ] "extern" "fn" IDENT "(" [ param_list ] ")" [ type_expr ] block ;
  extern_klang  = "extern" "klang" "fn" IDENT "(" [ param_list ] ")" [ type_expr ] ;
  ```
- **静态语义**：`extern fn name(params) Ret` 声明外部 C ABI 函数（无隐藏 env 参数，LLVM `declare` 外部符号，支持 `pub`、基础类型、指针、命名结构体、末尾 `...` 可变参数按 C 默认提升）；`extern fn name(params) Ret { ... }` 导出 C ABI 函数（无隐藏 env，符号为原名，供跨模块/外部调用）；`extern fn` 不可为 comptime/泛型，可作函数值（经内部 `internal` 包装 `@klang.extern_wrap.<symbol>(ptr %env, ...)` 适配隐藏 env）与接收者方法 `extern fn (self: T) name(...)`；`extern klang fn name(params) Ret` 声明内部 klang ABI 库函数（隐藏首参 `ptr %env`、不可变参、不可带函数体，直接调用传 `ptr null`，可作函数值）；内部非 `main` klang 函数带隐藏首参 `ptr %env`；`link-lib <path>` 静态库由 `build.klang` 或链接步骤消费。
- **动态语义**：`extern fn` 调用按目标平台 C ABI 传递参数与返回值；内部 klang 函数调用按隐藏 env + 普通参数；跨模块库/消费项目通过上述符号互操作。
- **ABI/降级**：C ABI 遵循目标平台调用约定；`extern fn` 出口无 env 参数且保持原名导出；内部 klang ABI 符号为函数名，隐藏首参 `ptr %env`，多文件模块内部符号按 R-MOD-002 改写为 `__f<file_id>$<name>`（`main` 保留原名，单文件模块保留原名），因此外部通过 `extern klang fn` 链接多文件模块 `pub fn` 时不能假设原符号名，稳定导出使用 `pub extern fn` 或单文件模块；可变参数按 C 默认提升（整数/浮点/指针）；结构体参数/返回按 R-ABI-002 的 C 兼容布局传递。
- **诊断**：
  - `extern function cannot be comptime or generic`：限制被违反。
  - `extern variable arguments require at least one named parameter`：非法可变参数声明。
  - `extern klang function cannot have a body`：内部 ABI 声明带函数体。
- **验收**：
  - 正向：`e2e: C ABI structs extern function values and asm operands`（既有断言）。
  - 负向：`e2e: extern variadic functions`。
- **实现**：`src/sema.zig`、`src/codegen.zig`、`src/driver.zig`
- **状态**：冻结

### R-ABI-005 内联汇编

- **级别**：必须
- **语法**：
  ```ebnf
  asm_expr = "asm" "(" string_literal [ "," string_literal [ "," expr { "," expr } ] ] ")" ;
  ```
- **静态语义**：`asm("...")` 无操作数形式生成 `call void asm sideeffect "<...>", ""()`；`asm("template", "constraints", operands...)` 形式要求约束用逗号分隔，至多一个以 `=` 开头的输出约束且输出操作数须为可变左值，输出操作数在前、输入在后；约束字符仅允许目标支持的合法集合，空约束、操作数/约束数量不匹配、非法操作数类型或非左值输出报错；模板与约束字符串必须为字符串字面量。
- **动态语义**：按 LLVM 内联汇编副作用语义执行；输出值写回对应左值；输入操作数求值后传入；汇编代码对内存/寄存器的副作用由 sideeffect 标记保证不被删除。
- **ABI/降级**：生成 LLVM `call <ty> asm sideeffect "<template>", "<constraints>"(<args>)`；有输出时返回 `ty` 并写回输出左值；无输出时 `call void`；符号约束与目标平台 LLVM 后端一致。
- **诊断**：
  - `asm requires string template`：模板不是字符串。
  - `asm constraint count does not match operand count`：约束与操作数数量不匹配。
  - `asm output operand must be a mutable lvalue`：输出不是可变左值。
- **验收**：
  - 正向：`e2e: C ABI structs extern function values and asm operands`（既有断言）。
  - 负向：`e2e: C ABI structs extern function values and asm operands`。
- **实现**：`src/parser.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-LOWER-001 控制流、`defer` 与内建 `for` 降级

- **级别**：必须
- **语法**：无
- **静态语义**：前端产出语义检查完成的 AST 与类型信息后，由 `src/codegen.zig` 生成 LLVM IR：`return .{ .err = e }`/`.ok = v` 构造对应标记联合值；`switch` 降级为 tag/取值条件分支并提取载荷；`defer` 在所有退出路径（`ret`、`break`、`continue`、错误返回、块末尾、`switch` 分支退出）前插入 cleanup 基本块，嵌套作用域按逆序链式清理；`for` 仅降级为内建源（数组/切片/字符串/整数范围）的索引循环，不生成 `iterate()`/`next()` 调用或协议分发；`if` 仅作为语句降级为条件分支（不产生值合并），`while` 按循环降级，`switch` 表达式按控制流合并生成值；`std.task`/`std.async` 等标准库原语通过对应运行时辅助与 @klang.* 内建降级，语言层不暴露协程关键字。
- **动态语义**：生成的 IR 必须保持源语义求值顺序与 `defer` 清理；错误标签分支与载荷提取结果与前端类型一致。
- **ABI/降级**：Result/Optional 按 R-ABI-003 构造与解包；switch 整数范围降级为比较链，标签分支读取偏移 0 的 `i8` tag；defer 清理块终结后跳转原目标基本块；for 索引循环变量与绑定使用独立 SSA 值，按源长度边界检查。
- **诊断**：
  - `codegen failed for function '<name>'`：IR 生成内部失败。
  - `unreachable codegen state`：类型/标签与 AST 不一致。
- **验收**：
  - 正向：`e2e: run defer order on return`、`e2e: run defer with switch return and loop break` 与既有 `e2e: comptime control flow and generic calls`。
  - 负向：`e2e: build errors for milestone 5 generics and if statements`。
- **实现**：`src/codegen.zig`
- **状态**：冻结

### R-LOWER-002 `comptime` 求值与单态化前端化

- **级别**：必须
- **语法**：无
- **静态语义**：`comptime` 求值在**前端/中端**完成，必须先于 LLVM IR 生成：编译器在语义分析阶段用编译期解释器执行 comptime 函数与表达式、常量传播与数组长度求值；泛型函数/结构体/接口在实例化点单态化并替换 `Self`/关联类型/值参数；交给 LLVM 后端的是已单态化、无泛型参数的函数与固定布局类型；comptime 是部分求值，不是宏系统，不生成字符串拼接代码。
- **动态语义**：无
- **ABI/降级**：单态化实例函数符号编码具体类型与值参数；comptime 常量直接作为 LLVM 常量；无效/未完成单态化的泛型残留不得进入 IR。
- **诊断**：
  - `internal error: unresolved generic type in codegen`：单态化不完整。
- **验收**：
  - 正向：`e2e: comptime value params in generic types and array lengths`（既有断言）。
  - 负向：`e2e: build errors for comptime evaluation`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-LOWER-003 优化管线与增量缓存

- **级别**：必须
- **语法**：无
- **静态语义**：优化管线按 `-Doptimize` 选择：Debug 使用 LLVM codegen 级别 0 与 `mem2reg,instcombine<no-verify-fixpoint>,simplifycfg`；ReleaseSafe/ReleaseSmall 使用 `default<O2>`；ReleaseFast 使用 `default<O3>`；`-Dlto` 追加 `globaldce` 全程序删除未使用内部函数并输出 `.bc`；增量缓存指纹包含源文件内容、依赖模块、产物名、优化级别、目标、LTO 开关与链接库内容/路径的 SHA-256；指纹一致且全部产物存在时跳过解析、语义检查、代码生成与链接；任何输入变化或产物缺失时重建；缓存失效不得产生错误产物或静默使用旧产物。
- **动态语义**：`klang run` 在缓存命中时仍实际运行可执行文件；缓存重建与全量构建输出等价。
- **ABI/降级**：优化 pass 由 `src/llvm_c.zig` 通过 LLVM-C 运行；增量缓存文件位于 `.klang/out/<name>.cache`；LTO 产物含 `.klang/out/<name>.bc`。
- **诊断**：
  - `cache fingerprint mismatch`：内部缓存校验失败（重建即可）。
- **验收**：
  - 正向：`e2e: incremental compilation and LTO`。
  - 负向：`e2e: build optimize modes and cross target`。
- **实现**：`src/driver.zig`、`src/llvm_c.zig`
- **状态**：冻结

### R-DWARF-001 调试信息

- **级别**：必须
- **语法**：无
- **静态语义**：调试构建必须为每个模块生成完整 DWARF 元数据：`!llvm.dbg.cu`、`!llvm.module.flags` 中 `Dwarf Version` 与 `Debug Info Version`、`DICompileUnit`、每个源文件 `DIFile`、`DISubroutineType`、带实际文件/起始行号的 `DISubprogram`、按语句/表达式位置生成的 `DILocation`、`DIBasicType` 与局部变量 `DILocalVariable`/`llvm.dbg.declare`；函数定义与指令附带对应 `!dbg` 位置；目标文件包含 `.debug_info` 等 DWARF 段；调试器能显示变量值、`Result` 的 tag 与 payload、接口值具体类型。
- **动态语义**：无
- **ABI/降级**：DWARF 发射通过 LLVM 调试元数据完成，不改变生成代码语义；ReleaseFast 可省略调试信息但 Debug 必须包含。
- **诊断**：
  - `missing debug information for function '<name>'`：内部调试元数据缺失诊断。
- **验收**：
  - 正向：`e2e: DWARF debug info generation`（既有断言：目标文件包含 `.debug_info`、源文件名、行号信息）。
  - 负向：`e2e: DWARF debug info generation`（调试信息断言）。
- **实现**：`src/codegen.zig`
- **状态**：冻结

### R-TARGET-001 目标平台矩阵与限制

- **级别**：必须
- **语法**：无
- **静态语义**：支持架构 `x86_64`、`x86`、`aarch64`、`arm`、`riscv64`、`wasm32`；支持 OS `linux`、`windows`、`macos`、`freestanding`；ABI `gnu`、`musl`、`none`、`msvc`；`arm-linux-musl` 映射为 `arm-linux-musleabihf`；`wasm32`/`freestanding` 目标上使用 `std.thread`/`std.task`/`std.async`/`std.sync` 互斥锁/读写锁/条件变量/通道/协程时，代码生成返回 `UnsupportedTarget` 并报 `not supported on wasm32/freestanding targets`；Windows 目标在 `main` 入口把 stdout/stderr 切为二进制模式（`_setmode(1, 32768)`/`_setmode(2, 32768)`），所有目标输出行尾统一 `\n`；`pthread_t` 在 32 位目标（`x86`/`arm`/`wasm32`）为 `i32`、64 位目标为 `i64`；`src/llvm_c.zig` 按目标初始化 LLVM 目标机（riscv64：`generic-rv64` 与 `+m,+a,+f,+d,+c`；arm：`generic` 与 `+vfp3,+d16,+thumb2,+neon`）；协程后端按 R-CORO-001 的目标矩阵选择。
- **动态语义**：无
- **ABI/降级**：显式目标通过 LLVM-C 初始化对应目标机并以 `zig cc -target <target>` 链接；Linux 目标产物可运行，其他部分目标仅交叉构建验证；不支持的架构/OS/ABI 组合报错。
- **诊断**：
  - `unknown target '<triple>'`：非法目标。
  - `not supported on wasm32/freestanding targets`：目标限制。
  - `UnsupportedTarget`：代码生成返回的不支持目标错误。
- **验收**：
  - 正向：`e2e: cross-target feature matrix`。
  - 负向：`e2e: std.iter reductions string time containers and target restrictions`（既有断言 `not supported on wasm32/freestanding targets`）。
- **实现**：`src/driver.zig`、`src/codegen.zig`、`src/llvm_c.zig`
- **状态**：冻结

## 14. 标准库契约

### R-STD-001 prelude、内建错误类型与组合子

- **级别**：必须
- **语法**：无
- **静态语义**：标准库是顶层 `std/` 目录下的独立 klang 项目，作为随编译器发布的锁定快照，模块逻辑名 `github.com/xinshenglife/klang_std`、版本 `v1.0.0`、快照内容与哈希固化在编译器二进制中；快照包含 `klang.mod` 与 `prelude.klang`，`Result`/`Optional` 及其 `unwrapOr`、`map`、`mapOr`、`isSome`、`isNone`、`isOk`、`isErr`、`toOptional`、`map_err`、`or_else`、`context` 组合子以普通 klang 泛型函数实现在 `std/prelude.klang`；`std.string.trim`、`eql`、`startsWith`、`endsWith`、`indexOf`、`contains` 以普通 klang 函数实现在 `std/string.klang`；`std.iter.zip`、`enumerate`、`filter`、`map`、`take`、`skip` 以普通 klang 泛型结构体与泛型函数实现在 `std/iter.klang`，其结果类型提供 `next()`；`std.iter.fold`、`any`、`all`、`count`、`find`、`position`、`last`、`nth`、`toSlice` 以普通 klang 函数实现在 `std/iter.klang`；`ArrayList` 与 `ArrayListUnmanaged` 的 `clearRetainingCapacity`、`pop`、`reverse`、`first`、`last`、`indexOf`、`contains`、`get`、`set`、`append`、`insert`、`appendSlice`、`orderedRemove`、`swapRemove`、`deinit`、`toOwnedSlice`、`ensureTotalCapacity`、`ensureUnusedCapacity`、`resize`、`shrinkRetainingCapacity` 外层接口以普通 klang 函数实现在 `std/array_list.klang`；编译器仅保留类型构造、迭代源/分配等底层原语、参数校验与调用桥接；其余 `std.*` 内建能力由编译器同一版本实现；标准库不从 `KLANG_PATH` 读取，也不接受 `klang.mod` `require` 或 `klang get` 从第三方缓存安装或覆盖。`std/prelude.klang` 提供 `Result` 与 `Optional` 的类型函数定义（见 R-ERR-003/R-OPT-001）；内建错误类型固定为：`ProcessError = struct { tag: error{Usage, NotFound, Io, Failed}, code: u8, message: []const u8 }`、`CastError = error{Overflow}`、`AllocError = error{OutOfMemory}`、`ThreadError = error{SpawnFailed}`、`TaskError = error{SpawnFailed}`、`CoroutineError = error{CreateFailed}`、`AsyncError = error{AsyncFailed}`、`TestError = error{ExpectFailed, UnexpectedError}`；`Result` 组合子：`Result.isOk(r)`/`Result.isErr(r)` 返回 `bool`；`Result.unwrapOr(r, default)` 要求 ok 类型非 `struct {}`，成功返回载荷否则返回 `default`；`Result.toOptional(r)` 要求 ok 类型非 `struct {}`，ok 转 `.some`、err 转 `.none`；`Result.map(r, f)` 对 ok 调用 `f` 并包装结果、err 透传；`Result.map_err(r, f)` 对 err 调用 `f` 并返回新错误、ok 透传；`Result.or_else(r, f)` 在 ok 时转换错误类型并保持成功、err 时调用 `f: fn(E) Result(T, F)`；`Result.context(r, ctx)` 在 err 时以 `ctx`（错误集值、字符串或带 payload 错误结构）替换错误并返回 `Result(T, CtxType)`；`Optional` 组合子见 R-OPT-001；对要求非 `struct {}` 的函数返回 `struct {}` 报错。
- **动态语义**：组合子仅在对应标签下调用用户函数，避免访问无效载荷；`map_err`/`or_else`/`context` 的返回错误类型由函数返回或上下文类型确定。
- **ABI/降级**：组合子为静态单态化的普通函数，内联或直接调用；Result/Optional 布局遵循 R-ERR-003/R-OPT-001；错误集扩展遵循 R-ERR-001。
- **诊断**：
  - `Result.map function must not return struct {}`：`map` 回调返回空结构体。
  - `Result.map_err function must not return struct {}`：`map_err` 回调返回空结构体。
  - `Optional.map function must not return struct {}`：`Optional.map` 回调返回空结构体。
- **验收**：
  - 正向：`e2e: optional and result combinators`（既有断言）。
  - 负向：`sema rejects Optional.map function returning void`。
- **实现**：`std/klang.mod`、`std/prelude.klang`、`std/string.klang`、`std/iter.klang`、`std/array_list.klang`、`std/embed.zig`、`src/stdlib.zig`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-STD-002 `std.io.print` / `std.io.println` 输出契约

- **级别**：必须
- **语法**：无
- **静态语义**：`std.io.print(x)` 不追加换行，`std.io.println(x)` 追加换行 `\n`；两者支持相同类型集合：字符串/字节切片、`bool`、全部整数（含 `i128`/`u128`）、`f16`/`f32`/`f64`/`f128`、错误集（打印标签名）、命名结构体（递归 `Name{ .f = v, ... }`，空结构体 `Name{}`）、`enum`（打印 `EnumName.field`）、`union` 与 `union(enum)`（带载荷变体打印 `Name{ .field = value }`，单元变体打印 `Name{ .field }`）、空结构体 `struct {}`、元组 `(a, b)`、`Optional(T)`（`some(v)`/`none`）、`Result(T, E)`（`ok(v)`/`err(e)`）、非 `u8` 数组/切片 `[a, b, ...]`、指针 `0x<hex>`、函数值 `fn@0x<hex>`、接口 `Name@0x<hex>`、`Allocator`（`Allocator`）；嵌套字符串加双引号并转义换行/制表/回车/引号/反斜杠；嵌套原始值复用无换行格式；`U*` 字符串 `println` 输出原字节加换行；其他未支持类型报 `unsupported type for std.io printing`。
- **动态语义**：字符串经 `printf("%.*s\n")`（`print` 无换行）输出；`bool` 经 `puts`/`printf`；≤64 位整数经 `printf` 格式；`i128`/`u128` 经 IR 辅助 `@klang.print.i128`/`@klang.print.u128` 逐位输出；`f16`/`f32` 经 `fpext` 转 `double` 后按 `%.6f` 风格输出；`f128` 按 IEEE binary128 位级转换为十进制（极大/极小/特殊值回退 `double` `%.20f`）；错误集通过标签 ID 选择标签名输出；结构体/元组/枚举/联合/可选/结果递归打印；指针/函数值/接口打印十六进制地址；空结构体输出 `struct {}`；所有输出以 `\n` 结尾（`print` 除外）。
- **ABI/降级**：`println`/`print` 降级为对 `printf`/`puts`/`putchar` 及 IR 打印辅助函数的调用；字符串输出保持原始字节（不截断 NUL，长度用 `%.*s`）；Windows 二进制模式保证 `\n` 不转为 `\r\n`。
- **诊断**：
  - `'std.io.println' does not support type '<T>'` / `'std.io.print' does not support type '<T>'`：打印不支持的类型。
  - `'std.io.println' cannot print a 'struct {}' value` / `'std.io.print' cannot print a 'struct {}' value`：直接打印空结构体值。
- **验收**：
  - 正向：`e2e: println composites`、`e2e: println prints enum and union`（`enum`、无标签 `union`、`union(enum)` 载荷/单元变体打印）。
  - 负向：`e2e: println rejects empty struct composite`（既有断言）。
- **实现**：`src/sema.zig`、`src/codegen.zig`（含 `enum`、`union` 与 `union(enum)` 打印）
- **状态**：冻结

### R-STD-003 容器 `std.ArrayList` 与 `std.ArrayListUnmanaged`

- **级别**：必须
- **语法**：无
- **静态语义**：`std.ArrayList(T)` 布局 `{ptr, len, cap, allocator}`；支持 `init(allocator)`、`append(v)`、`appendSlice(slice)`、`clearRetainingCapacity()`、`pop() Optional(T)`、`insert(index, v)`、`get(index)`、`set(index, v)`、`first()`、`last()`、`indexOf(v) Optional(usize)`（整数/布尔/浮点/指针元素）、`contains(v) bool`、`reverse()`（原地反转）、`orderedRemove(index)`、`swapRemove(index)`（返回被移除元素）、`ensureTotalCapacity(n)`、`ensureUnusedCapacity(additional)`、`resize(new_len, value)`（均返回 `Result(struct {}, AllocError)`）、`shrinkRetainingCapacity(new_len)`、`deinit()`、`toOwnedSlice() Result([]T, AllocError)` 与 `.items` 字段；`std.ArrayListUnmanaged(T)` 布局 `{ptr, len, cap}`，支持 `init()`、`append(allocator, v)`、`appendSlice(allocator, slice)`、`clearRetainingCapacity()`、`pop()`、`deinit(allocator)`、`toOwnedSlice(allocator)`、`get(index)`、`set(index, v)`、`first()`、`last()`、`indexOf(v)`、`contains(v)`、`reverse()`、`insert(allocator, index, v)`、`orderedRemove(allocator, index)`、`swapRemove(allocator, index)`、`ensureTotalCapacity(allocator, n)`、`ensureUnusedCapacity(allocator, additional)`、`resize(allocator, new_len, value)`、`shrinkRetainingCapacity(allocator, new_len)` 与 `.items` 字段；`T` 不得为 `struct {}`；越界索引报运行时错误；容量不足时倍增策略经 allocator `realloc` 扩容，失败返回 `.err = .OutOfMemory`；`toOwnedSlice` 转移所有权并清空原列表。
- **动态语义**：`append` 追加到末尾；`pop` 空时 `.none` 否则返回最后一个元素并减 len；`insert` 在 `index` 前插入并右移元素；`orderedRemove` 保持顺序左移，`swapRemove` 以末尾元素覆盖目标并减 len；`reverse` 原地翻转；`clearRetainingCapacity` 仅 len 置 0 保留容量；`deinit` 释放底层内存并将指针置空。
- **ABI/降级**：列表为普通结构体布局；容量扩容与元素搬移使用 `malloc`/`realloc`（经 allocator 回调）与 `llvm.memmove`/`llvm.memcpy`；`ArrayList(T)` 的方法为单态化静态函数。
- **诊断**：
  - `ArrayList payload cannot be struct {}`：元素类型为空结构体。
  - `ArrayList index out of bounds`：运行时索引越界。
  - `unknown ArrayList method '<name>'`：未支持方法。
- **验收**：
  - 正向：`e2e: run ArrayList insert remove and pop`、`e2e: ArrayListUnmanaged insert remove ensure resize shrink`、`e2e: ArrayList capacity growth doubling and resize shrink`、`e2e: ArrayListUnmanaged capacity growth doubling and resize shrink`、`e2e: ArrayList growth failure preserves existing elements`、`e2e: ArrayList shrinkRetainingCapacity rejects new_len above len`。
  - 负向：`sema accepts ArrayList methods and rejects invalid usage`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-STD-004 `std.string`

- **级别**：必须
- **语法**：无
- **静态语义**：`std.string.eql(a, b)`、`startsWith(s, prefix)`、`endsWith(s, suffix)`、`contains(s, needle)` 接受字符串/字节切片并返回 `bool`（长度检查与 `memcmp`，空串语义正确：`startsWith(s,"") == true`、`endsWith(s,"") == true`、`contains(s,"") == true`）；`indexOf(s, needle)` 返回 `Optional(usize)`（空 needle 返回 `.some = 0`，未找到返回 `.none`）；`trim(s)` 去除首尾 ASCII 空白（空格 `0x20`、制表 `0x09`、换行 `0x0A`、回车 `0x0D`）并返回子切片；参数必须是字符串/字节切片，否则报错。
- **动态语义**：参与比较的字节按无符号字节序比较；`indexOf` 返回首个匹配起点；`trim` 不分配新内存，返回原切片视图。
- **ABI/降级**：降级为长度检查与 `memcmp`/`memchr` 或逐字节比较循环；`trim` 通过边界指针计算生成新切片；无堆分配。
- **诊断**：
  - `std.string function requires string or byte slice arguments`：参数类型不符。
- **验收**：
  - 正向：`e2e: string search trim and list reverse`（既有断言）。
  - 负向：`e2e: reject invalid std.string struct usage`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-STD-005 `std.time`

- **级别**：必须
- **语法**：无
- **静态语义**：`std.time.timestamp()` 经 libc `time(null)` 返回 Unix 秒数 `i64`；`std.time.nanoTimestamp()` 经 `timespec_get` 返回纳秒时间戳 `i64`；`std.time.millis()` 经 `timespec_get` 返回毫秒时间戳 `i64`；`std.time.sleep(ms)` 接受 `i64` 毫秒并调用 `Sleep`（Windows）或 `usleep`（其他目标）；非整数参数报错。
- **动态语义**：时间戳为自 Unix 纪元起的正/负时间值（当前时间通常为正）；`sleep` 阻塞当前线程至少 `ms` 毫秒（`ms` 为负按 0 或平台行为处理，规范要求参数校验拒绝负值并报错）；`nanoTimestamp`/`millis` 与 `timestamp` 在秒级保持一致。
- **ABI/降级**：`timestamp` 调用 `time(null)` 返回 `i64`（平台 `time_t` 宽度不同时按目标转换）；`timespec_get` 返回结构体后计算秒/纳秒；`sleep` 在 Windows 调用 `Sleep`（`u32`，超过上限分片或截断实现需保证至少睡眠请求值）、其他目标 `usleep`（毫秒转微秒，注意参数范围）；无隐式分配。
- **诊断**：
  - `std.time.sleep requires integer milliseconds`：参数类型不符。
  - `std.time.sleep duration must be non-negative`：负数毫秒。
- **验收**：
  - 正向：`e2e: time nanosecond timestamps and task completion`（既有断言）。
  - 负向：`e2e: reject negative sleep duration`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-STD-006 `std.iter` 组合子、标准库迭代器与物化

- **级别**：必须
- **语法**：无
- **静态语义**：`std.iter` 不实现也不要求任何语言级迭代协议或接口，组合子结果不是 `for` 的可迭代源；组合子返回标准库迭代器类型 `std.iter.Iterator(T)`（具体结构体类型，可用于变量类型标注），由调用方使用 `while` 显式调用 `it.next() Optional(T)` 消费：`.some(v)` 得到下一个元素，`.none` 表示耗尽；`next()` 是标准库类型的普通实例方法，不是 `for` 协议；源仅支持内建源：数组（自动退化为切片）、切片、字符串、整数范围 `a..b`（左闭右开）以及其它 `std.iter.Iterator(...)` 结果（可串联）；提供组合子：`std.iter.zip(a, b)` 返回 `std.iter.Iterator((A, B))`（长度取较短者）、`std.iter.enumerate(src)` 返回 `std.iter.Iterator((usize, T))`、`std.iter.filter(src, pred: fn(T) bool)`/`std.iter.map(src, f: fn(T) U 且 U 非 struct {})`/`std.iter.take(src, n)`/`std.iter.skip(src, n)` 返回 `std.iter.Iterator(T)`；归约：`std.iter.fold(src, init, f: fn(Acc, T) Acc)`（初始值不得为 `struct {}`）、`std.iter.any(src, pred)`/`all(src, pred)` 短路返回 `bool`、`count(src)` 返回 `usize`；查找：`std.iter.find(src, pred) Optional(T)`、`position(src, pred) Optional(usize)`、`last(src) Optional(T)`、`nth(src, n) Optional(T)`（负索引或越界返回 `.none`）；上述归约/查找函数接受内建源或 `std.iter.Iterator(T)` 并内部单遍消费；物化：`std.iter.toSlice(allocator, it) Result([]T, AllocError)` 将有限迭代器消费并复制为调用方拥有的切片（耗尽后迭代器再调用 `next()` 返回 `.none`；分配失败返回 `.err = .OutOfMemory` 并清理已分配内存）；物化后的切片/数组可用 `for` 遍历；`std.iter` 不提供 `for` 特化、不要求用户类型实现协议。
- **动态语义**：组合子按源顺序单遍消费元素并惰性产出；`zip` 在任一源耗尽时结束；`enumerate` 索引从 0 递增；`take` 产出前 `n` 个后结束（`n` 为负按 0 处理并结束）；`skip` 跳过前 `n` 个（`n` 为负按 0 处理）；`filter` 仅产出谓词为 `true` 的元素；`map` 每次 `next` 调用一次函数；`fold` 从左到右以 `acc = f(acc, elem)` 归约；`any`/`all` 遇短路条件提前结束；`toSlice` 分配 `[]T` 并复制全部元素，调用方负责用 allocator 释放；`while` 消费循环由调用方显式写 `it.next()` 与 `Optional` 分支。
- **ABI/降级**：组合子为单态化标准库结构体类型，字段保存源视图/当前状态/内部迭代器；`std.iter.Iterator(T).next()` 返回 `Optional(T)`，布局遵循 R-OPT-001；`toSlice` 使用传入 `Allocator` 分配并经 `memcpy` 复制；无任何 `for` 循环特化降级，标准库不生成 vtable 或协议 thunk。
- **诊断**：
  - `std.iter.map function must not return struct {}`：`map` 回调返回空结构体。
  - `std.iter.fold initial value cannot be struct {}`：`fold` 初始值非法。
  - `std.iter combinator requires builtin source or std.iter.Iterator`：源不是内建源或标准库迭代器。
  - `std.iter.toSlice requires an allocator argument`：缺少分配器或首参不是分配合约。
  - `'std.iter.toSlice' expects a ... as second argument`：第二参数不是标准库迭代器（消息中说明期望的迭代器类型）。
- **验收**：
  - 正向：`e2e: std.iter.toSlice collects values and exhausts iterator`、`e2e: std.iter.Iterator annotation and toSlice materialization`、`e2e: std.iter map take and skip`、`e2e: run std.iter zip enumerate and filter`、`e2e: run std.iter with range and custom iterator sources`、`e2e: std.iter find position last and nth`、`e2e: std.iter combinator edge cases and laziness`。
  - 负向：`e2e: reject invalid std.iter.toSlice arguments`、`e2e: reject mismatched abstract type initializer`、`e2e: reject for over custom type interface and std.iter iterator`。
- **实现**：`src/sema.zig`、`src/codegen.zig`、`std/iter.klang`（组合子结果结构体、`next()` 状态机、`toSlice` 均以普通 klang 泛型结构体/泛型函数实现在 `std/iter.klang` 快照；编译器仅保留内建迭代源包装与 `.next()` 原语、参数与元素类型校验和调用桥接；`std.iter.Iterator(T)` 变量注解按元素类型校验初始化值；`for` 已拒绝 `std.iter` 迭代器与自定义协议源）
- **状态**：冻结

### R-STD-007 内建类型名与类型标注校验

- **级别**：必须
- **语法**：无
- **静态语义**：以下类型名可用于显式类型标注：`Thread`/`std.thread.Thread`、`Task`/`std.task.Task`（泛型实参可写 `Task(T)`）、`Coroutine`/`std.coroutine.Coroutine`、`std.iter.Iterator(T)`、`std.async.Future(T)`、`std.sync.Atomic(T)`、`std.sync.Channel(T)`、`std.sync.Mutex`、`std.sync.RwLock`、`std.sync.Condvar`、`std.ArrayList(T)`、`std.ArrayListUnmanaged(T)`、`std.mem.Allocator`、`std.string.String`、`std.string.Text`、`std.string.CharsIterator`、`std.Build.Target`、`std.Build.Artifact`；变量声明的注解若为抽象类型（`Task`、`Result(Task, ...)`、`std.iter.Iterator(T)`、`Future`）必须按初始化值校验为对应具体类型；`undefined` 不允许用于上述抽象类型注解；`std.iter.Iterator(T)` 不可作为 `for` 的迭代源（见 R-CTRL-002）；类型名不可用时的未定义名称报错。
- **动态语义**：无
- **ABI/降级**：内置类型名在单态化后替换为具体结构体/迭代器/任务布局；`std.Build.Target`/`Artifact` 仅构建宿主程序可用。
- **诊断**：
  - `abstract type '<T>' cannot be initialized with '<U>'`：初始值与抽象类型标注不匹配。
  - `undefined is not allowed for abstract type '<T>'`：抽象类型使用 `undefined`。
- **验收**：
  - 正向：`e2e: declarations and for bindings require explicit types`、`e2e: std.iter.Iterator annotation and toSlice materialization`（覆盖 `std.iter.Iterator(T)` 按元素类型校验初始化）。
  - 负向：`e2e: reject mismatched abstract type initializer`（覆盖元素类型不匹配、非迭代器初始化、`undefined`、泛型实参数量错误与 `for` 拒绝）。
- **实现**：`src/sema.zig`（变量声明检查 `std.iter.Iterator(T)` 抽象类型并校验初始化值的具体迭代器元素类型）
- **状态**：冻结

### R-STD-008 `std.assert(cond, msg)` 运行时断言

- **级别**：必须
- **语法**：无（方法调用 `std.assert(cond, msg)`）
- **静态语义**：`std.assert(cond, msg)` 是标准库运行时断言，固定接受 2 个参数：`cond` 必须为 `bool`，`msg` 必须为字符串或字节切片（`[]const u8`/`[]u8`、字符串字面量或 `[N]u8` 数组）；返回类型为 `struct {}`，仅用于语句位置；参数数量或类型不符报编译诊断；`std.assert` 属于运行时断言层，失败行为与 `panic` 相同，不可恢复、不可由 `Result` 捕获；不要与语言内建 `unreachable`（控制流不可达断言）或 `std.testing.expectEq`（测试断言，返回 `Result` 不 panic）混用。
- **动态语义**：先从左到右求值 `cond` 与 `msg`；`cond` 为 `true` 时不触发 panic，继续执行后续语句；`cond` 为 `false` 时立即走 panic 路径，向 stderr 输出 `panic: ` 前缀与 `msg` 字节原样内容及换行，再调用 `abort()` 以非零异常终止进程；终止前不执行 `defer`、不返回调用方、不执行后续语句。
- **ABI/降级**：条件为真直接跳转到继续执行的基本块；条件为假进入失败块，调用 `@klang.panic(ptr %msg_ptr, i64 %msg_len)` 后紧跟 LLVM `unreachable`；消息字符串/切片按 `{ptr, i64}` 提取指针与长度；不产生堆分配。
- **诊断**：
  - `'std.assert' expects 2 arguments, found <n>`：参数数量不为 2。
  - `'std.assert' condition must be bool, found '<T>'`：条件类型不是 `bool`。
  - `'std.assert' message must be a string, found '<T>'`：消息类型不是字符串或字节切片。
  - 运行期：`panic: <msg>` 输出到 stderr 并 abort。
- **验收**：
  - 正向：`e2e: std.assert panics on false condition`。
  - 负向：`e2e: reject invalid assert calls`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-STD-009 `std.testing` 测试断言与收集器

- **级别**：必须
- **语法**：无（静态方法调用 `std.testing.<断言>(...)`；实例方法调用 `t.<断言>(...)`，其中 `t: *std.testing.T`）
- **静态语义**：`TestError = error{ExpectFailed, UnexpectedError}`；以下断言全部返回 `Result(struct {}, TestError)`，不 panic、不输出 stderr、不终止进程：`expectEq(actual, expected)` / `expectNe(actual, expected)` 接受 2 个参数且类型一致（字符串与 `u8` 字节切片之间允许混合），支持整数、浮点、`bool`、`enum`、错误集、字符串与 `u8` 字节切片、切片、数组、空结构体、字段均受支持的命名结构体、`union(enum)`（各载荷均受支持）、`Result`（ok/err 载荷均受支持）与 `Optional`（载荷受支持），其他类型报不支持诊断；`expectTrue(cond)` / `expectFalse(cond)` 要求 `cond: bool`；`expectOk(r)` / `expectErr(r)` 要求 `r` 为 `Result`；`expectSome(opt)` / `expectNone(opt)` 要求 `opt` 为 `Optional`；`all(results)` 只接受位置项一元元组字面量 `.{ ... }`，每项必须为 `Result(struct {}, TestError)`，按从左到右求值遇首个 `.err` 短路返回；`unwrapOk(r)` 接受 `Result(T, E)` 并返回 `Result(T, TestError)`（`.ok` 返回载荷，`.err` 映射为 `.UnexpectedError`）；`std.testing.T` 结构体字段为 `failed: bool` 与 `failures: std.ArrayList(TestFailure)`，`TestFailure` 字段为 `message: []const u8`、`file: []const u8`、`line: u32`、`col: u32`；`T` 的 `expectEq`/`expectNe`/`expectTrue`/`expectFalse`/`expectOk`/`expectErr`/`expectSome`/`expectNone` 方法返回 `struct {}`，记录失败但不中断执行；`file`/`line`/`col` 由编译器在调用点填入（文件为项目相对路径且以 `/` 分隔，行列从 1 开始）；断言层与语言内建 `unreachable`、运行时断言 `std.assert` 的失败行为严格分离。
- **动态语义**：求值参数并按类型比较（互不修改）：整数/enum/错误集按底层位相等比较，`bool` 比较真假，浮点按 `oeq`（NaN 与自身不相等），字符串与字节切片先比长度再逐字节 `memcmp`，其他切片先比长度再逐元素比较，数组逐元素、结构体逐字段、`union(enum)` 比 tag 与活跃载荷、`Result` 比 tag 与活跃 `.ok`/`.err` 载荷（不比较非活跃槽）、`Optional` 比 tag 且 `.some` 时比载荷；相等返回 `.ok = .{}`，否则返回 `.err = .ExpectFailed`（`expectNe` 相等时返回 `.err = .ExpectFailed`）；失败消息固定为 `values are not equal`/`values are equal`/`expected true, found false`/`expected false, found true`/`expected ok, found err`/`expected err, found ok`/`expected some, found none`/`expected none, found some`；`T` 方法失败时向 `failures` 追加一条 `TestFailure` 并把 `failed` 置 `true`，成功时无副作用。
- **ABI/降级**：`Result(struct {}, TestError)` 布局 `{ i8 tag, i8 ok_payload, i32 err_payload }`；`ExpectFailed`/`UnexpectedError` 错误 ID 分别为 `fnv1a32("ExpectFailed")`/`fnv1a32("UnexpectedError")`；`TestFailure` 布局 `{ %klang.slice, %klang.slice, i32, i32 }`；`std.testing.T` 布局为 `{ i8 failed, %klang.ArrayList(TestFailure) }`；`all` 与 `unwrapOk` 降级为内联控制流；不引用 `@klang.panic` 或 `abort`。
- **诊断**：
  - `'std.testing.expectEq' expects 2 arguments, found <n>`：eq/ne 参数数量不为 2（`expectNe` 与 `std.testing.T.` 前缀同理）。
  - `'std.testing.expectEq' does not support type '<T>'`：比较类型不在支持集合。
  - `'std.testing.expectEq' arguments must have the same type, found '<A>' and '<B>'`：两参数类型不一致且不是字符串/字节切片组合。
  - `'std.testing.expectTrue' expects a bool argument, found '<T>'`：bool 断言参数类型不符（`expectFalse` 同理）。
  - `'std.testing.expectOk' expects a Result value, found '<T>'` / `'std.testing.expectSome' expects an Optional value, found '<T>'`：结果/可选断言类型不符。
  - `'std.testing.all' expects 1 argument, found <n>` / `'std.testing.all' expects a tuple of assertion results` / `'std.testing.all' elements must be 'Result(struct {}, TestError)', found '<T>'`：`all` 调用形态错误。
  - `'std.testing.unwrapOk' expects 1 argument, found <n>` / `'std.testing.unwrapOk' expects a Result value, found '<T>'`：`unwrapOk` 调用形态错误。
  - `std.testing has no method '<name>' (supported: expectEq, expectNe, expectTrue, expectFalse, expectOk, expectErr, expectSome, expectNone, all, unwrapOk)`：未知静态方法。
  - `std.testing.T has no method '<name>' (supported: expectEq, expectNe, expectTrue, expectFalse, expectOk, expectErr, expectSome, expectNone)`：未知 `T` 方法。
- **验收**：
  - 正向：`e2e: std.testing.expectEq reports mismatch without panic`、`e2e: test builtins all and unwrapOk`、`e2e: test structural equality`、`e2e: test blocks collect failures with t`。
  - 负向：`e2e: reject invalid assert calls`、`e2e: test syntax and semantic diagnostics`。
- **实现**：`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-TEST-001 `test` 块与测试运行器

- **级别**：必须
- **语法**：
  ```ebnf
  test_decl = "test" string_literal [ "(" "t" ":" "*" "std" "." "testing" "." "T" ")" ] block ;
  ```
- **静态语义**：`test` 是关键字，不能作标识符，也不存在 `#[test]` 等属性/宏标记；测试名必须是非空字符串字面量；可选参数只允许精确形式 `(t: *std.testing.T)`；测试块无参时返回 `struct {}` 或 `Result(struct {}, TestError)`（`return;` 等价 `return .{};`，无隐式 fallthrough 时返回成功），带 `t` 参数时只能返回 `struct {}`（返回其他值报 `test block with 't' parameter must return 'struct {}'`）；同文件内测试可访问该文件全部 `pub` 与非 `pub` 声明，跨文件只能经 `from ... import ... as ...` 访问 `pub` 声明；测试名在项目内必须唯一，重复报 `duplicate test name '<name>'`；测试编译时忽略所有 `main` 函数且不要求 `main`；`klang build` 忽略全部 `test` 块（测试块内语义错误不影响 `klang build`）；`klang fmt` 按普通声明格式化 `test` 块并保持幂等。
- **动态语义**：`klang test` 收集项目内全部 `.klang`（排除构建输出目录与 `build.klang`，含 `*_test.klang`、`test/` 与任意源码内嵌 `test` 块），按项目相对路径（`/` 分隔）排序后按文件内声明顺序执行；测试逐个运行，无 `t` 测试返回 `.err` 或带 `t` 测试结束后 `t.failed` 为真则标记失败并继续执行其余测试；**不捕获 panic**：测试内 panic 直接终止进程；默认顺序执行，`--parallel` 后置阶段 2；输出：stdout 先打印 `running <N> tests`，每个测试打印 `test "<name>" ... ok` 或 `test "<name>" ... FAILED`；带 `t` 失败打印每个 `  at <file>:<line>:<col>` 与 `    <message>`；直接返回 `.err` 打印 `  error: <tag>`；末尾打印 `<P> passed, <F> failed`；存在失败时 stdout 汇总后 stderr 打印 `error: Failed` 且退出码 1，成功退出码 0 且 stderr 为空；`--verbose` 在每个测试前打印 `starting test "<name>"`；`--list` 仅按发现顺序每行打印 `test "<name>"` 且不编译不运行；`--filter <substr>` 运行名称包含子串的测试；`--run <exact>` 仅运行精确同名测试，未找到时 stderr 报 `error: test '<name>' not found` 并退出 1；过滤后无测试时 stdout 打印 `no tests found` 并退出 0；`--filter` 与 `--run` 互斥；参数错误（缺值/重复/互斥/未知 flag）stderr 报对应错误并退出 2。
- **ABI/降级**：每个测试生成内部符号 `__klang.test.<i>`，返回布局同 `Result(struct {}, TestError)`（带 `t` 测试返回 `struct {}`）；运行器由 codegen 生成 `define i32 @main()`，在测试模式下跳过全部用户 `main`。
- **诊断**：
  - `expected test name string literal after 'test'` / `test name must not be empty`：测试名缺失或为空。
  - `test block parameter must be 't: *std.testing.T'`：参数形式错误。
  - `expected '{' to start test block`：缺少测试块体。
  - `test block with 't' parameter must return 'struct {}'`：带 `t` 测试返回非 `struct {}`。
  - `duplicate test name '<name>'`：跨文件/文件内重复测试名（附 `<file>:<line>:<col>`）。
  - `unknown test flag '<arg>'` / `--filter requires a value` / `--run requires a value` / `duplicate flag '--filter'` / `duplicate flag '--run'` / `--filter and --run cannot be used together`：测试命令行参数错误。
  - `error: test '<name>' not found`：`--run` 未匹配。
- **验收**：
  - 正向：`e2e: test discovery and pass`、`e2e: test builtins all and unwrapOk`、`e2e: test blocks collect failures with t`、`e2e: test structural equality`、`e2e: test cli flags`、`e2e: test visibility rules`、`e2e: test build ignores test blocks`、`e2e: fmt formats test blocks`。
  - 负向：`e2e: test failure`、`e2e: test no files`、`e2e: test syntax and semantic diagnostics`、`e2e: test panic is not captured`。
- **实现**：`src/lexer.zig`、`src/ast.zig`、`src/parser.zig`、`src/fmt.zig`、`src/packages.zig`、`src/sema.zig`、`src/codegen.zig`、`src/driver.zig`、`src/main.zig`
- **状态**：冻结

### R-STD-010 `std.string.String` 拥有缓冲区字符串

- **级别**：必须
- **语法**：无（静态方法 `std.string.String.init(allocator, source)` / `std.string.String.fromBytes(allocator, source)`；实例方法 `asSlice` / `len` / `capacity` / `isEmpty` / `deinit` / `append` / `asText` / `charCount` / `isValidUtf8`）
- **静态语义**：`std.string.String` 是标准库结构体类型，字段为 `bytes: []u8`、`cap: usize`、`allocator: std.mem.Allocator`（字段私有，禁止字段访问与结构体字面量构造）；表示调用方拥有的可变字节缓冲区，不保证内容为合法 UTF-8；`init` / `fromBytes` 复制 `source`（`[]const u8` / 字符串字面量 / `[N]u8`）的字节到新分配缓冲区，返回 `Result(std.string.String, AllocError)`，分配失败为 `.err = .OutOfMemory`，空源分配 1 字节且 `len` / `cap` 置 0；`asSlice()` 返回 `[]u8` 别名视图；`len()` 返回字节长度 `usize`；`capacity()` 返回已分配容量 `usize`；`isEmpty()` 返回 `bool`；`append(source)` 与 `deinit()` 要求接收者为可赋值左值，`append` 按倍增策略扩容（新 `cap = max(old_cap * 2, 4, new_len)`，分配失败保留原缓冲区并返回 `.err = .OutOfMemory`），返回 `Result(struct {}, AllocError)`；`deinit()` 释放缓冲区并清零字段，返回 `struct {}`；`asText()` 校验 UTF-8 后返回 `Result(std.string.Text, std.string.Utf8Error)`；`charCount()` 返回 `Result(usize, std.string.Utf8Error)`，非法 UTF-8 为 `.err = .InvalidUtf8`；`isValidUtf8()` 返回 `bool`。
- **动态语义**：`init` / `append` 由 `std/string.klang` 通过 allocator 原语分配 / 重分配并复制字节；`append` 扩容失败时原指针 / 长度 / 容量不变；`asSlice` 返回的视图与内部缓冲区共享存储，写入直接反映到 `String`；`deinit` 后再使用为未定义。
- **ABI/降级**：结构体布局 `{ %klang.slice, i64, %klang.allocator }`，其中 `%klang.slice = { ptr, i64 }`、`%klang.allocator = { ptr, ptr, ptr, ptr }`；方法实现在 `std/string.klang`，编译器仅保留类型布局与字段隐私 / 打印 ABI，无 vtable。
- **诊断**：
  - 参数数量 / 类型不符、未知方法、非左值接收者、字段访问、字面量构造均报编译错误（见 `e2e: reject invalid std.string struct usage`）。
- **验收**：
  - 正向：`e2e: std.string.String owned buffer utf8 basics`、`e2e: std.string.String allocation failure and invalid utf8`。
  - 负向：`e2e: reject invalid std.string struct usage`。
- **实现**：`std/string.klang`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

### R-STD-011 `std.string.Text` / `std.string.CharsIterator` / `std.string.Utf8Error`

- **级别**：必须
- **语法**：无（静态方法 `std.string.Text.from(source)`；实例方法 `asSlice` / `byteLen` / `charCount` / `isEmpty` / `charAt` / `sliceChars` / `chars`；`std.string.CharsIterator.next()`）
- **静态语义**：`std.string.Text` 是标准库结构体，字段 `bytes: []const u8`（私有，禁止字段访问与字面量构造），表示保证为合法 UTF-8 的不可变字节视图，无 `deinit`、不拥有内存；`Text.from(source)` 严格校验 `source` 为合法 UTF-8（拒绝 0x80–0xC1 前导、过长编码 C0/C1 与 E0/A0 等、代理区 ED/9F–BF、超 U+10FFFF F4/90+、截断），成功返回 `Result(std.string.Text, std.string.Utf8Error)`，失败返回 `.err = .InvalidUtf8`；`asSlice()` 返回 `[]const u8`；`byteLen()` 返回字节长度 `usize`；`charCount()` 返回码点数 `usize`（构造已校验，不返回错误）；`isEmpty()` 返回 `bool`；`charAt(i)` 返回 `Optional(u32)`（第 `i` 个码点，越界 `.none`）；`sliceChars(start, end)` 返回 `Optional(std.string.Text)`（字符区间 `[start, end)`，越界或 `start > end` 返回 `.none`）；`chars()` 返回自定义迭代器 `std.string.CharsIterator`（不是切片，也不是 `std.iter` 通用迭代器），其 `next()` 要求可赋值左值并返回 `Optional(u32)`，按码点顺序产出、耗尽返回 `.none`；`std.string.Utf8Error = error{InvalidUtf8}`。
- **动态语义**：`from`、UTF-8 校验、`charCount`、`charAt`、`sliceChars`、`next` 均由 `std/string.klang` 纯 klang 算法实现；`from` 单遍严格校验；`charCount` 统计非续接字节数；`charAt` / `sliceChars` / `next` 逐码点解码，越界返回 `.none`；`Text` 的所有视图共享源字节，不分配。
- **ABI/降级**：`Text` 布局 `{ %klang.str }`（`%klang.str = { ptr, i64 }`）；`CharsIterator` 布局 `{ %klang.str, i64 }`；方法实现在 `std/string.klang`，编译器仅保留类型布局与字段隐私 ABI，无 vtable、无堆分配。
- **诊断**：
  - 非法 UTF-8 在 `from` 处返回 `.err = .InvalidUtf8`（运行期结果，非 panic、非编译错误）。
  - 参数数量 / 类型不符、未知方法、非左值 `next`、字段访问、字面量构造均报编译错误（见 `e2e: reject invalid std.string struct usage`）。
- **验收**：
  - 正向：`e2e: std.string.Text utf8 validation and traversal`、`e2e: std.string.Text sliceChars boundaries and empty text`。
  - 负向：`e2e: reject invalid std.string struct usage`。
- **实现**：`std/string.klang`、`src/sema.zig`、`src/codegen.zig`
- **状态**：冻结

## 15. 附录：实现差距与规则索引

### 15.1 本版本标记为 `实现中` 的规则

本版本全部规则均为 `冻结` 或 `非目标`，无 `实现中` 规则。此前差异（`std.Build` 宿主 API、`klang fmt` 100 列折行、`std.iter.toSlice` 与 `std.iter.Iterator(T)` 标注、`klang mod download` 联网预下载、`enum`/`union` 打印）均已补齐并更新验收用例。

### 15.2 验收总清单

- 每条规则“验收”字段列出的自动化断言全部通过；
- 规范结构校验用例 `spec rule format is machine checkable` 通过；
- 实现规则必须保持既有 e2e 断言不弱化、不删除；
- 标记 `实现中` 的规则在实现完成后更新状态为 `冻结` 并补齐对应验收断言。

---

**一句话**：klang 是 Zig 的显式哲学 + Rust 的错误/可选契约 + Go 的接收者可读性和模块工具链 + 统一的 interface 收口 + 全库层并发模型 + 显式绑定控制流 + 约定优先构建 + LLVM 语义降级层；本规范以可判定条目、诊断与自动化验收约束实现。
