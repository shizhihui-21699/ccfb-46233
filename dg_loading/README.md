# 危险货物道路运输装车配载校验服务（Ruby）

调度员把要上同一辆车的危险货物按 **UN 编号**逐行录入，本服务完成：

1. 按 UN 编号查出 **类别、项别、包装类别**（以及运输类别、限量/例外数量代码、隔离键）；
2. 按 **隔离表** 逐对判定两种货物能否同车，能同车的给出分隔档位（隔离1 / 隔离2）；
3. 计算 **小数量豁免点数**：未超门槛时数字隔离与专项资质要求放宽（禁止同车永不放宽）；
4. **限量（LQ）/ 例外数量（EQ）包装** 走独立门槛，不进点数表；
5. 核验 **车辆车型批准/道路运输证类别** 与 **押运员从业资格/专项标注** 是否与所装货物匹配。

规则依据为 JT/T 617《危险货物道路运输规则》（对标 ADR）的**教学简化版**，见文末「简化与边界」。

## 目录结构

```
dg_loading/
├── data/
│   ├── un_catalog.yml        # UN 编号目录（47 个常用编号，类别/项别/包装类别等）
│   └── segregation.yml       # 隔离规则表（allow / separate_1 / separate_2 / forbid）
├── lib/dg_loading/
│   ├── un_catalog.rb         # UN 目录查询（查不到返回 nil，fail-closed）
│   ├── segregation_table.rb  # 隔离查表（笛卡尔积取最严，精确配对→通配→默认）
│   ├── exemption_calculator.rb # 豁免点数 + LQ/EQ 独立门槛
│   ├── qualification_checker.rb # 车辆/押运员资质匹配与豁免放宽
│   ├── loading_validator.rb  # 编排器：解析→查表→豁免→隔离→资质→报告
│   ├── models.rb             # CargoItem / Vehicle / Escort / Finding / LoadReport
│   └── errors.rb
├── exe/dg_loading_check      # CLI 入口（人类可读 / --json）
├── examples/payload.json
├── test/                     # minitest，52 个用例
├── Rakefile
└── Gemfile
```

## 快速开始

```bash
# 内置演示（豁免成立、隔离要求被放宽并留痕）
ruby exe/dg_loading_check --demo

# 校验录入文件
ruby exe/dg_loading_check examples/payload.json

# 机器可读 JSON；也支持标准输入
cat payload.json | ruby exe/dg_loading_check - --json

# 跑测试
rake            # 或 ruby -Ilib -Itest -e 'Dir.glob("test/**/*_test.rb").each{|f| require File.expand_path(f)}'
```

退出码：`0` = 通过或附条件通过（可装车）；`1` = 有硬性违规（禁止装车）；`2` = 输入/数据文件错误。

## 录入格式

```json
{
  "cargoes": [
    {"un": "UN2014", "quantity_kg": 100},
    {"un": "UN1203", "quantity_kg": 30, "packing": "limited"},
    {"un": "UN1845", "quantity_kg": 0, "packing": "excepted", "packages": 40}
  ],
  "vehicle": {
    "plate": "京A-DG002",
    "approvals": ["OX", "FL", "AT"],
    "classes_allowed": ["3", "4", "5", "9"],
    "max_load_kg": 8000
  },
  "escort": {
    "name": "李押运",
    "qual_classes": ["3", "4", "5", "9"],
    "specials": []
  }
}
```

- `packing`：`regular`（默认，普通包装）/ `limited`（限量 LQ）/ `excepted`（例外数量 EQ，须带 `packages` 包件数）。
- 目录中 `lq`/`eq` 为空的编号声明对应包装类型会直接判违规（`LQ_NOT_PERMITTED` / `EQ_NOT_PERMITTED`）。

## 规则口径（简化版）

### 1. UN 目录与 fail-closed

每个 UN 编号给出类别 `klass`、项别 `division`（含次要危险性，如 `5.1(8)`）、包装类别 `packing_group`（I/II/III，部分类别无）、运输类别 0–4、LQ 限值、EQ 代码（E0–E5）和隔离键数组 `seg_keys`。

**查不到的 UN 编号直接产出 `UN_NOT_FOUND` 违规并禁止装车，绝不臆造分类。**

### 2. 隔离表（四档）

| 规则 | 含义 |
|---|---|
| `allow` | 允许同车，无分隔要求 |
| `separate_1` | 隔离1：包件间距 ≥1 m，或不同隔间/区域 |
| `separate_2` | 隔离2：完整隔板/独立舱室，间距 ≥2 m |
| `forbid` | 禁止在同一运输单元运输 |

两种货物各带主项别+次要危险性多个隔离键，做**笛卡尔积逐对查表取最严**；查表顺序为精确配对 → 跨大类通配（如 1.1–1.3/1.5 项爆炸品对非爆炸品一律 forbid、放射性对其他大类一律 separate_2）→ 同键默认 allow → 默认 allow。

### 3. 豁免点数（ADR 1.1.3.6 / JT/T 617.1 简化）

普通包装：`点数 = 净质量(kg) × 运输类别系数`，整车合计 ≤ **1000 点**。

| 运输类别 | 系数 | 单车净重上限 |
|---|---|---|
| 1 | 50 | 20 kg |
| 2 | 20 | 50 kg |
| 3 | 5 | 200 kg |
| 4 | 1 | 1000 kg |
| 0 | 不适用豁免 | 车上有 TC0 普通包装即豁免不成立 |

- **限量包装 LQ**：不计点，按整车 LQ 包件**总毛重 8000 kg** 另算；
- **例外数量 EQ**：不计点，按整车**包件总数 1000 件**另算；
- 任一门槛被突破即豁免不成立，并输出对应 blocker。

### 4. 豁免成立时哪些放宽、哪些不放宽

| 要求 | 豁免成立时 |
|---|---|
| `forbid` 禁止同车 | **永不放宽**，仍判违规 |
| `separate_1/2` 数字隔离 | 放宽为可同车，输出 `SEGREGATION_RELAXED` 留痕 |
| 车型专项批准 EX/FL/OX | 降为 notice 提示（基础 AT 场景不涉及） |
| 押运员专项标注（爆炸品/剧毒/毒性气体/感染性/放射性） | 降为 notice 提示 |
| 道路运输证类别经营许可 | **始终强制** |
| 押运员基础从业资格、必须配备押运员 | **始终强制** |
| 核定载质量（超载） | **始终强制** |

### 5. 车辆/押运资质映射（简化）

- 1.1/1.2/1.3/1.5 项 → `EXIII`；1.4/1.6 项 → `EXII`（EXIII 可向下覆盖 EXII）；
- 第 3 类或 2.1 项 → `FL`；第 5 类 → `OX`；其余 → `AT`；
- 押运员专项：`explosive` / `radioactive` / `infectious` / `toxic_gas` / `highly_toxic`。

## 报告结构

- `status`：`pass` / `pass_with_conditions` / `fail`；
- `violations`（error，硬性）、`conditions`（warning，可同车但须落实分隔）、`relaxed_notices`（豁免放宽留痕）；
- `segregation_findings`：每对货物的命中键、查表方式、原始规则、放宽后生效规则；
- `exemption`：点数、逐行折算明细、LQ 毛重、EQ 件数与全部 blocker。

## 简化与边界（投产前必须处理）

1. **数据集仅 47 个常用 UN 编号**，投产须替换为 JT/T 617.3 附录《道路运输危险货物一览表》全量数据；隔离表同为教学整理，须以正式标准条文复核。
2. **计量口径统一按 kg**：标准中压缩气体按 L、爆炸品按净爆炸物质量、部分条目按件数计；接入真实计量字段后需在 `ExemptionCalculator` 分流。
3. 第 1 类爆炸品内部按**项别**给规则，未细分相容性组（A–S），正式配装组互斥规则更复杂。
4. 罐体运输、IBC、散装、有限的放射性临界安全指数（CSI/TI）、7 类辐射剂量隔离等未建模。
5. LQ/EQ 只做总量门槛，未校验目录中的**单包件限值**与 EQ 内外包件数量配比。
6. 豁免放宽范围是工程化简化（数字隔离放宽、基础资质不放宽），属地交通运输主管部门可能有更严口径，上线前须合规确认。
