# 后备箱开关（Trunk）车控协议 — 静态逆向报告

目标二进制：`work/ios_ext/bin/GRIRemoteIOV`（11,645,072 B，thin arm64）
宿主 App：`GeelyLynkco.main`（139,641,504 B）
方法：纯静态反汇编（capstone）+ ObjC/Swift 元数据解析。**未向任何车辆或网络接口发请求。**

生成日期：2026-12-01

---

## 0. 一句话结论

**静态证据已完全闭环，但「开/关」对应哪条 serviceId 有两条并存通路，需实车验证选一。**
`GRITrunkLockParams` 的参数体 100% 确定是 `[{"key":"target","value":"trunk"}]`，
`command` 恒为 `"start"`（开合方向由 serviceId 编码，不靠 command 翻转）。
**主推**：开 `RDU` / 关 `RDL`（App 常规车控分发器实际走的路径）。
**备选**：开 `RTU` / 关 `RTL`（`commandType=1` 专用通路）。
**RFD(35) 不是后备箱**，是香氛 —— `carapp/src/CommandConsole.swift:61` 的注释需要改。

---

## 1. `GRITrunkLockParams` 类结构

### 1.1 继承链（ObjC class_t 逐级解析，确定）

| 层级 | 类名 | instanceSize | ivar 表 |
|---|---|---|---|
| 4 | `GRITrunkLockParams` | 104 | `lock`, `cmdVersionType`, `commandType` |
| 3 | `GRIRemoteControlBaseParams` | 80 | `serviceId`, `command` |
| 2 | `GRIRequestParams` | 64 | `host`, `traceId`, `vin`, `extraHeaders`, `operateType` |
| 1 | `NSObject` | — | — |

class_t 地址：`0x28DB80`（isa `0x2FA760`，super `0x2C3988`，ro `0x28DB18`）
→ super ro `0x2C3920`（`GRIRemoteControlBaseParams`）→ 再上 `0x2C60E8`（`GRIRequestParams`）。

### 1.2 自己的 ivar（`__IVARS__` @ `0x24CB68`，entsize=32，count=3，确定）

| # | ivar 名 | 类型 | align | size | offset_slot 全局变量 |
|---|---|---|---|---|---|
| 0 | `lock` | `B`（Bool） | 0 | 1 | `0x3059F8` |
| 1 | `cmdVersionType` | `q`（Int 包装 `GRICmdVersionType`） | 3 | 8 | `0x305A00` |
| 2 | `commandType` | `q`（Int 包装 `GRILockCommandType`） | 3 | 8 | `0x305A08` |

基类 ivar（`__IVARS__` @ `0x262828`）：

| # | ivar 名 | 类型 | offset_slot |
|---|---|---|---|
| 0 | `serviceId` | `q`（`GRIServiceIdType`） | `0x3065B0` |
| 1 | `command` | `q`（`GRIRemoteCommandType`） | `0x3065B8` |

> 三路独立证据一致：ObjC `__IVARS__`、Swift `__swift5_fieldmd`（FieldDescriptor @ `0x201EB4`，
> numFields=3，字段 `lock: Sb` / `cmdVersionType` / `commandType`）、`__INSTANCE_METHODS__` 的 getter/setter 对。

### 1.3 方法表（`__INSTANCE_METHODS__` @ `0x28DA38`，count=9，确定）

| # | selector | type encoding | imp |
|---|---|---|---|
| 0 | `lock` | `B16@0:8` | `0x41324` |
| 1 | `setLock:` | `v20@0:8B16` | `0x413A8` |
| 2 | `cmdVersionType` | `q16@0:8` | `0x41484` |
| 3 | `setCmdVersionType:` | `v24@0:8q16` | `0x41508` |
| 4 | `commandType` | `q16@0:8` | `0x415E4` |
| 5 | `setCommandType:` | `v24@0:8q16` | `0x41668` |
| 6 | `initWithLock:cmdVersionType:commandType:` | `@36@0:8B16q20q28` | `0x41838`（Swift body `0x4178C`） |
| 7 | `serviceParameters` | `@16@0:8` | `0x41864`（thunk）/ `0x418F4`（body） |
| 8 | `initWithServiceId:command:` | `@32@0:8q16q24` | `0x41954` |

> `initWithServiceId:command:` 是 **Swift `unavailable` 桩**：`0x41954`/`0x41928` 都做
> `adrp x0,#0x1b6000; add #0x310`（`"GRIRemoteIOV.GRITrunkLockParams"`）+ `adrp x2,#0x1b5000; add #0xfb0`
> （`"init(serviceId:command:)"`）+ `mov w1,#0x1f; mov w3,#0x18; bl #0x1a3518`（`_swift_stdlib_reportUnavailable`）。
> ⇒ **该类不能用 serviceId 直接构造，必须 `init(lock:cmdVersionType:commandType:)`。**

---

## 2. `serviceParameters` getter 与键值常量（确定）

Symbol：`_$s12GRIRemoteIOV18GRITrunkLockParamsC17serviceParametersSaySDySSypGGSgvg` = **`0x418F4`**

```
0x418f4  stp  x29, x30, [sp, #-0x10]!
0x418f8  mov  x29, sp
0x418fc  mov  x0, #0x6174
0x41900  movk x0, #0x6772, lsl #16
0x41904  movk x0, #0x7465, lsl #32      ; x0 = "target"   (6 字符)
0x41908  mov  x2, #0x7274
0x4190c  movk x2, #0x6e75, lsl #16
0x41910  movk x2, #0x6b,   lsl #32      ; x2 = "trunk"    (5 字符)
0x41914  mov  x1, #-0x1a00000000000000  ; 小串 tag = 0xE6 → 长度 6
0x41918  mov  x3, #-0x1b00000000000000  ; 小串 tag = 0xE5 → 长度 5
0x4191c  bl   #0x4a434                  ; 通用 {"key":…,"value":…} 组装器
0x41920  ldp  x29, x30, [sp], #0x10
0x41924  ret
```

⇒ **返回 `[{"key": "target", "value": "trunk"}]`**

辅助确认：
- Swift 小字符串 tag 编码 = `0xE0 | len`（实测 `-0x1a`→0xE6、`-0x1b`→0xE5、`-0x1c`→0xE4、`-0x1d`→0xE3），
  故 `-0x1a`=6="target"、`-0x1b`=5="trunk" 正确。
- helper `0x4A434`（x0=key 小串, x1=key tag, x2=value 小串, x3=value tag）内部硬拼 `"key"`（`0x4A4BC: mov w8,#0x656b; movk w8,#0x79,lsl#16`）与 `"value"`，返回单元素数组。
- 同族对照（同一 helper，证明模式）：
  - `GRIVehicleLockParams` @ `0x41294` → `{"key":"door","value":"all"}`
  - `GRIHoodLockParams` @ `0x41F50` → `{"key":"target","value":"hood"}`
  - `GRITankFlagLockParams` @ `0x423DC` → `{"key":"target","value":"tank-flap"}`

---

## 3. `init` 里的 serviceId / command 赋值（确定）

Swift body：`0x4178C`（由 ObjC thunk `0x41838` 重排参数后进入；Swift allocating entry `0x41744`）

```
0x41798  adrp x8,#0x305000 ; ldr x8,[x8,#0x9f8] ; strb w0,[x20,x8]   ; lock          (ivar slot 0x3059F8)
0x417a4  adrp x8,#0x305000 ; ldr x8,[x8,#0xa00] ; str  x1,[x20,x8]   ; cmdVersionType(slot 0x305A00)
0x417b0  adrp x8,#0x305000 ; ldr x8,[x8,#0xa08] ; str  x2,[x20,x8]   ; commandType   (slot 0x305A08)
0x417bc  cmp  x1,#1 ; mov w8,#7 ; cinc x8,x8,ne            ; x8 = (cmdVersionType==1 ? 7 : 8)
0x417c8  mov  w9,#5 ; cinc x9,x9,ne                        ; x9 = (cmdVersionType==1 ? 5 : 6)
0x417d0  cmp  x2,#1 ; mov w10,#0xa ; csel x8,x10,x8,eq     ; commandType==1 → x8 = 10
0x417dc  mov  w10,#9 ; csel x9,x10,x9,eq                   ; commandType==1 → x9 = 9
0x417e4  tst  w0,#1 ; csel x8,x9,x8,ne                     ; lock → 取 x9，否则取 x8
0x417ec  adrp x9,#0x306000 ; add x9,x9,#0x5b0 ; ldr x9,[x9] ; str x8,[x20,x9]   ; ← 写 serviceId
0x417fc  adrp x8,#0x306000 ; add x8,x8,#0x5b8 ; ldr x8,[x8] ; mov w9,#1 ; str x9,[x20,x8] ; ← 写 command = 1
0x41810  mov  x0,#0 ; bl #0xf082c                            ; super.init
```

### 3.1 serviceId 全映射表（确定）

| lock | cmdVersionType | commandType | serviceId raw | **serviceId** |
|---|---|---|---|---|
| false | 0 | 0 | 8 | **RDU** |
| true | 0 | 0 | 6 | **RDL** |
| false | 1 | 0 | 7 | **RDU_2** |
| true | 1 | 0 | 5 | **RDL_2** |
| false | 0/1 | 1 | 10 | **RTU** |
| true | 0/1 | 1 | 9 | **RTL** |

`GRIServiceIdType` 明文来自 `desc` @ `0xF0EB0`（跳转表 `0x1AD86D`，base `0xF0EE4`，`target = base + byte*4`）：

- idx6 → `0xF10CC`：`mov w0,#0x4452; movk w0,#0x4c,lsl#16; ret` ⇒ `0x004C4452` = **"RDL"**
- idx8 → `0xF10F4`：`mov w0,#0x4452; movk w0,#0x55,lsl#16; ret` ⇒ `0x00554452` = **"RDU"**
- idx9 → `0xF1004`：`add x0,x9,#1,lsl#12; ret`（共享尾块，dispatcher 序言预置 `x9 = 0x004C4452`）⇒ `0x004C5452` = **"RTL"**
- idx10 → `0xF10E4`：`mov w8,#0x4452; movk w8,#0x55,lsl#16; orr x0,x8,#0x1000; ret` ⇒ `0x00555452` = **"RTU"**
- idx35 → `0xF0F2C`：`mov w8,#0x415a; movk w8,#0x44,lsl#16; add x0,x8,#0x4f8; ret` ⇒ `0x00444652` = **"RFD"**
- idx5 → `0xF10A0` ⇒ `52 44 4c 5f 32` = **"RDL_2"**；idx7 → `0xF1054` ⇒ **"RDU_2"**

### 3.2 `command` 恒为 `"start"`（确定）

init 无条件 `mov w9,#1; str w9,[serviceId+8]`（ivar slot `0x3065B8`）。
`GRIRemoteCommandType.desc` @ `0xF0D40`（13 项，跳转表 `0x1AD860`，base `0xF0D74`，dispatcher 前置默认 `"start"`）：
idx1 = `"start"`（target `0xF0DEC` 仅 `ret`，复用默认 x0）。
⇒ **开和关都是 `"command": "start"`**，不要用 `"stop"`。

---

## 4. RFD(35) 不是后备箱（确定，三条独立证据）

1. **唯一把 `#0x23` 写进 serviceId 的代码在香氛类里**：`GRIFragranceParams.init(open:channel_id:level:code:duration:)` @ `0x6C29C`，body：
   `0x6C358 tst w27,#1` → `0x6C35C adrp x8,#0x306000; add #0x5b0; ldr x8,[x8]` → **`0x6C368 mov w9,#0x23`** → `0x6C36C str x9,[x20,x8]` → `0x6C370 cinc x8,x21,eq`（command=open?1:2）。
   全二进制扫 `mov #0x23` 共 66 处，只有这一处流向 serviceId 槽。
2. `GRIFragranceParams.serviceParameters` @ `0x6C57C` 拼的是 `"channel_*"` 多字段结构，与 trunk 的单 `target` 对完全不同。
3. Android `dex_strings.txt`：`CarAbnormal_RFDoor`(207322)、`RFDoor_Win`(222050) ⇒ **RF = Rear/…Door**；且 dex 里只有 `SERVICE_ID_RFD_2`(559291)，没有 `SERVICE_ID_RFD`。

> ⇒ `carapp/src/CommandConsole.swift:61` 的 `.init(index: 35, code: "RFD", note: "后备箱？")`
> 应改为「**香氛**」；`carapp/PROTOCOL.md` 里 35=RFD 的行同样要标注。

### 3 个候选 serviceId 的归属判断（确定）

| idx | code | 归属 | 依据 |
|---|---|---|---|
| 9 | **RTL** | 后备箱/尾门 **关**（lock 方向） | `GRITrunkLockParams` init 在 `lock=true, commandType=1` 时算出 9；`GRICmdVersionType`/`GRILockCommandType` 各 2 值 |
| 10 | **RTU** | 后备箱/尾门 **开**（unlock 方向） | 同上，`lock=false, commandType=1` → 10 |
| 35 | **RFD** | **香氛** | 见上三条 |

---

## 5. 枚举取值域

### 5.1 `GRILockCommandType`（确定）

- 声明：`@0x1E59E0`，flags=0x52（kind=18 enum），无 payload，`+24`（numEmptyCases）= **2**。
- `init(rawValue:)` 桩 `0x4BC94` → `b #0x38280`；实体 `0x38280`：`cmp x0,#1; cset w1,hi; csel x0,xzr,x0,hi; ret`
  ⇒ **rawValue 值域 {0, 1}，越界返回 nil，只有 2 个 case，无 payload。**
- **case 名静态不可得**（Swift 无 payload enum 不导出 case 名：无 fieldmd、无 `__swift5_reflstr` 条目、`OMn`/`ON` 描述符里只有 metadata accessor 指针）。
  **语义只能由 init 反推**：
  - `0` → 走通用门锁服务，serviceId ∈ {RDU, RDL, RDU_2, RDL_2}，靠 `target=trunk` 定位部件；
  - `1` → 走部件专用开合服务，trunk → {RTU, RTL}。

### 5.2 `GRICmdVersionType`（确定）

- 声明：`@0x1E57A0`，flags=0x52，`+24` = **2**，同样 `init(rawValue:)` → `0x38280` ⇒ **值域 {0,1}**。
- 语义（由 serviceId 反推）：`0` = 基础服务（`RDU`/`RDL`），`1` = 第二版服务（`RDU_2`/`RDL_2`）。

### 5.3 App 侧 `TrunkLockParamType`（确定值域，名字不可得）

- main 二进制 `@0x106D6B46C`，flags=0x52、numPayload=0、**numEmpty=2** ⇒ 2 个 case。
- App 包装类 `GRIVehicleControl.TrunkLockParams` @ `0x106D6B488`（flags=0xC0000050，numFields=3）：
  FieldDescriptor @ `0x106DEBE34` → `lock: Sb`、`paramType: TrunkLockParamType`、`commandType: …`
  ⇒ App 的 `paramType` 就是 Swift 侧 `cmdVersionType` 那一维（App 有 `init(paramType:commandType:)`，
  selector `paramType:commandType:` @ `0x1069576F8`）。

---

## 6. App 端实际怎么调它（确定，两处构造点）

### 6.1 常规车控分发器（**这是主路径**）

函数 `0x102AC52C4`（`sub sp,sp,#0x60`）是一个大 switch：读某 int ivar（部件类型 rawValue），
`sub x8,x8,#0x18; cmp x8,#0x4a; b.hi` → `adrp x9,#0x10667F000; add #0xE40`（u16 跳转表）→ `br`。
每个 case 形态一致：读同一个 Bool ivar，然后构造不同 `*Params` 类（horn / hood / window / trunk / PM2.5）。
桩归属：`0x1063773A8`→`GRIFlashHornParams`、`0x106377228`→`GRIHoodLockParams`、`0x106377FCC`→`GRIVehicleWindowParams`、
`0x106379DC0`→`GRIRefreshPM25AndInnerTempParams`、**`0x106377480`→`GRITrunkLockParams.init`**。

trunk case 逐指令：

```
0x102ac57d0  adrp x8,#0x107d76000 ; ldr x19,[x8,#0x748] ; add x0,x20,x19 ; bl #0x106384c74  ; swift_beginAccess
0x102ac57ec  ldrb w19,[x20,x19]                 ; 读状态 Bool
0x102ac57f0  mov  x0,#0 ; bl #0x10637748c        ; GRITrunkLockParams.CMa
0x102ac5800  mov  w8,#1
0x102ac5804  bic  w0,w8,w19                     ; lock = !状态位
0x102ac5808  mov  x1,#0                         ; cmdVersionType = 0
0x102ac580c  mov  x2,#0                         ; commandType   = 0
0x102ac5810  bl   #0x106377480                  ; init(lock:cmdVersionType:commandType:)
```

⇒ **常规车控恒 `cmdVersionType=0, commandType=0`，只靠 `lock` 二选一 → RDU / RDL。**

### 6.2 ICC 通道（备选路径）

函数 `0x102A4E00C`：

```
0x102a4e02c  adrp x8,#0x107d76000 ; add #0xef8 ; ldr x20,[x8]   ; ivar 槽（lock）
0x102a4e038  … bl #0x106384c74 ; 0x102a4e04c ldrb w20,[x22,x20]  ; lock
0x102a4e050  adrp x8,#0x107d76000 ; add #0xf08 ; ldr x21,[x8]   ; ivar 槽（paramType）
0x102a4e070  ldr  x21,[x22,x21]                                 ; commandType = paramType.rawValue
0x102a4e074  mov  x0,#0 ; bl #0x10637748c                       ; CMa
0x102a4e084  mov  x0,x20 ; 0x102a4e088 mov x1,#0 ; 0x102a4e08c mov x2,x21
0x102a4e094  bl   #0x106377480                                  ; init
0x102a4e09c  adrp x8,#0x107ac3000 ; ldr x1,[x8,#0x898]          ; selref "applyIcc:"
0x102a4e0a4  bl   #0x106383ec4                                   ; objc_msgSend(…, applyIcc:)
```

入参类是 `ICCTrunkLockParams`（main cstring `v32@0:8@"ICCTrunkLockParams"16@?<v@@"ICCCmdResponse">24`）。
⇒ **只有这条 ICC 通道会把 `paramType`（= commandType）传成 1，从而落到 RTU/RTL。**

---

## 7. 可发 JSON 报文

### 7.1 主推（App 常规车控路径，`commandType=0`）

开后备箱：
```json
{"command":"start","serviceId":"RDU",
 "setting":{"serviceParameters":[{"key":"target","value":"trunk"}]}}
```

关后备箱：
```json
{"command":"start","serviceId":"RDL",
 "setting":{"serviceParameters":[{"key":"target","value":"trunk"}]}}
```

### 7.2 备选（专用通道，`commandType=1`）

开后备箱：
```json
{"command":"start","serviceId":"RTU",
 "setting":{"serviceParameters":[{"key":"target","value":"trunk"}]}}
```

关后备箱：
```json
{"command":"start","serviceId":"RTL",
 "setting":{"serviceParameters":[{"key":"target","value":"trunk"}]}}
```

> 四条都是 `"command":"start"`；开/关方向由 serviceId 编码。
> 若车型走 `cmdVersionType=1`（App 在旧协议车上），主推组换成 `RDU_2` / `RDL_2`。

### 7.3 两组的语义差异（重要，写代码前先看）

| 组 | serviceId | 物理含义（推断） |
|---|---|---|
| 主推 | `RDU` / `RDL` + `target=trunk` | **后备箱锁扣的解锁 / 上锁**（和车门 `RDU`/`RDL` + `door/all` 同一套服务，靠 `target` 选部件） |
| 备选 | `RTU` / `RTL` | **电动尾门的升起 / 落下**（部件专用通道，`commandType=1`） |

App 主路径（6.1）的按钮语义是一个**二态切换**：读当前状态位 `b`，`lock = !b`
→ 关着时发 `RDU`（开扣），开着时发 `RDL`（关扣）。所以主推组确实覆盖"开关"动作；
但如果是**电动尾门**车型，用户点"打开后备箱"期望的是整个尾门升起，那要走 `RTU`。
建议：先试主推组，若只听到锁扣响、门不升起，改发 `RTU` / `RTL`。

---

## 8. 置信度汇总

| 结论 | 置信度 | 依据 |
|---|---|---|
| `GRITrunkLockParams` 继承 `GRIRemoteControlBaseParams`（→`GRIRequestParams`） | **确定** | class_t 逐级解析 + 符号 `vpWvd` 对齐 |
| 3 个 ivar `lock:Bool` / `cmdVersionType` / `commandType` | **确定** | `__IVARS__` + Swift fieldmd + getter/setter 三路一致 |
| `serviceParameters = [{"key":"target","value":"trunk"}]` | **确定** | `0x418F4` 逐指令 + 小串 tag 编码实测 + door/hood/tank-flap 同族对照 |
| `command` 恒 `"start"` | **确定** | init 无条件写 1 + `GRIRemoteCommandType.desc` idx1="start" |
| serviceId 六路映射 8/6/7/5/10/9 | **确定** | `0x4178C` 逐指令 + `desc` 跳转表明文 |
| `RFD(35)` = 香氛，非后备箱 | **确定** | `GRIFragranceParams` 唯一 `mov #0x23` 写槽 + 其 getter 结构 + dex `RFDoor` |
| `RTL`(9) = 关 / `RTU`(10) = 开 | **待验证** | 由 `lock×commandType` 映射 + 命名对称性推定，无字面语义表 |
| `GRILockCommandType` 值域 {0,1} | **确定** | `init(rawValue:)` @ `0x38280` 的 `cmp x0,#1` + desc `+24=2` |
| `GRILockCommandType` **case 名** | **未找到** | Swift 无 payload enum 不导出 case 名（无 fieldmd / 无 reflstr） |
| 真车走 RDU/RDL 还是 RTU/RTL | **待验证** | 两条路径都物理存在；主推 App 常规分发器（`commandType=0`） |

---

## 9. 建议的 Swift 改动（`carapp/src/Api.swift`，本报告未改代码）

照现有 `CarCommand.unlock()` / `windowAjar()` 风格新增：

```swift
/// 开后备箱（逆向依据：GRITrunkLockParams.init(lock:cmdVersionType:commandType:)
///   lock=false, cmdVersionType=0, commandType=0 → serviceId=RDU，
///   serviceParameters 由 0x418F4 拼出 [{"key":"target","value":"trunk"}]）
static func trunkOpen() -> [String: Any] {
    ["command": "start", "serviceId": "RDU",
     "setting": ["serviceParameters": [["key": "target", "value": "trunk"]]]]
}

/// 关后备箱（同 init：lock=true → serviceId=RDL；command 同样是 "start"）
static func trunkClose() -> [String: Any] {
    ["command": "start", "serviceId": "RDL",
     "setting": ["serviceParameters": [["key": "target", "value": "trunk"]]]]
}
```

若要试专用通道，另备一组 `RTU` / `RTL` 版本（同一 `serviceParameters`），
建议做成一个 `let useDedicatedTrunkChannel = false` 开关，实车验证后固化其一。
