# 格式与打包

## 判断导入路径

| 入口或需求 | 选择与边界 |
| --- | --- |
| 在 iPhone 上进入 Apple Watch「添加表盘」 | 原生 .watchface 保存系统支持的表盘与配置。先核对模板及复杂功能槽位，无法靠改文件名新增任意指针和日历层。第三方选择器跳转到此页时沿用同一判断。 |
| 在 Clockology 内导入并同步全屏盘 | 默认用 .clock2。首次导入先在 iPhone 检查预览与时间，再同步到 Apple Watch 的 Clockology。熄屏、刷新频率和返回系统时间受设备行为影响。 |
| 明确要旧版 .ocs | 用目标 App 已能打开的 .ocs 作结构样本。见过的 JSON 示例由 assets 和 clockStandard 组成，后者含 version、title、canvas、layers。逐项核对图层对素材的引用和动态能力。附带工具只构建 .clock2。 |

本技能采用一个实际样本验证过的子集。一次在 Clockology 4.1.0 build 3272 上的用户反馈确认修订版可打开。此经验只适用于该次测试。不同版本、表盘家族和第三方导出物可能另有结构。遇到未知格式，保留原包，先比较该版本最小可用导出物。

## 图层清单

将素材放在清单所在目录或其子目录。每个 file 都是相对清单的路径。图层数组从底到顶排列。宽高和坐标均为整数点，x 向右、y 向下，原点在屏幕中心。下面的字体名和资源名是示意值，应替换为真实文件与字体内部 PostScript 名。

```json
{
  "name": "Calendar S9",
  "layers": [
    {"type":"image", "file":"Plate.png"},
    {"type":"date", "file":"Calendar.ttf", "font":"Calendar-Regular", "format":"dd", "size":13, "x":64, "y":0, "color":"#191919FF", "label":"Date"},
    {"type":"hand", "file":"Sub.png", "kind":"seconds", "x":0, "y":56, "w":54, "h":54},
    {"type":"hand", "file":"Hour.png", "kind":"twelveHours", "shadow":true},
    {"type":"hand", "file":"Minute.png", "kind":"minute", "shadow":true},
    {"type":"image", "file":"Hub.png"}
  ]
}
```

- **image**。第一层必须是底盘 PNG。PNG 和指针的默认 w、h 为 199、242。小图要显式填写尺寸，保持图片与显示框比例一致。静态遮罩、轴帽和固定夹板也用 image。
- **hand**。PNG 自身中心是轴心。kind 逐字使用 `twelveHours`、`twentyFourhours`、`minute`、`seconds`。支持 `"clockwise": false`。shadow 打开轻投影，已有投影的图层避免叠加。
- **date**。需有合法嵌入权限的字体。file 指向实际 TTF 或 OTF，font 对应内部名称，size 取整数，format 用日期格式，color 为 #RRGGBBAA。uppercase 为可选布尔值。默认宽高分别为 max(100, size) 和 max(20, size)。普通数字与整组连字指针均可绘制。
- **label**。建议标注功能和周期，便于排查。同款变体使用独立名称、文件名和字体前缀，避免同名字体缓存污染。

## 构建与检查

以下命令在技能根目录执行。输入路径可为绝对路径。先把目录名改为实际项目路径。新包不能与已有包、ZIP 或预览目录重名。

```sh
python3 scripts/clock2.py build project/face.json out/Dial-v1.clock2 --at "2027-01-11 10:08:27" --locale zh_CN
python3 scripts/clock2.py check out/Dial-v1.clock2
swift scripts/render.swift out/Dial-v1.clock2 out/January "2027-01-01 06:30:00" zh_CN --month
swift scripts/render.swift out/Dial-v1.clock2 out/Leap "2028-02-29 23:59:59" en_US
```

- build 生成同名 ZIP 及 `<名称>-previews`。目录内含 41mm、45mm、detail、gallery 和 thumbnail PNG。Swift 在 macOS 通过 Foundation 解档，ImageIO 解码，CoreText 排版。预览按公历 UTC+8 模拟，同一日期并不自动代表其他时区。只预览自己制作或可信来源的包。
- 单独 render 时传入新目录。加 `--month` 需要同时给时间和区域，另输出该月逐日 45 mm PNG 及字形日志。映射指针期望得到单字形，若出现 multi 检查字体回退、连字表和输入。普通日历文字允许多字形。
- 无 macOS 时可用 `python3 scripts/clock2.py build project/face.json out/Dial-v2.clock2 --thumb project/thumbnail.png`。此路径只做 Python 结构检查，需另备已渲染的 PNG 封面，推荐 669×798、主体 597×726 居中。不会生成多尺寸预览。检查通过不代表 Swift 字体排版或真机加载通过。
- 仅生成日期环字体需要 fontTools。优先使用已有环境，缺少时在工作目录创建虚拟环境，执行 `python3 -m venv .venv` 和 `.venv/bin/python -m pip install fonttools`，再用该解释器调用 date_ring.py。不要把虚拟环境放进技能包。

## 加载出错时的顺序

1. 锁定 App 版本、导入入口和一个已验证的最小包。保留能打开的基线，先构建纯底盘和时分针，再逐组加上秒针、日期和其余复杂功能。
2. 运行 check。此子集是二进制 plist 内的 NSKeyedArchiver 字典，按引用解析 `$top`、`NS.keys` 和 `NS.objects`。核对 faceSettingsData 是 JSON 字节、thumbnailImageData 是 PNG 字节。不要把归档对象的数组位置写死在读取器中。
3. 按 [schema6.json](../assets/schema6.json) 保留默认设置。检查 fullScreen、schemaVersion 6、7 个配置组、首组 `clkComplicatonFamily` 为 999，其余 6 个为 7。此处保留文件里的字段拼写。每次重建一套新的 UUID。
4. **逐层检查全部 handLayerSetting.kind，包括背景和日期层**。实遇错误是 `second`，可加载版本使用 `seconds`。即使该图层不转动，应用解码时也可能先校验嵌套枚举。仅转换文件后缀或验证 JSON 语法无助于定位这类问题。
5. 核对嵌入 PNG、字体名、字体二进制、日期格式大小写和缩略图。若指针转偏，先检查画布中心和图层尺寸。若只在某区域缺字，先记录日期格式化后的实际字符串。
6. 最后回读已写出的主文件并比较 ZIP 内容。检查器的拒绝可能表示超出当前工具范围，保留用户原件，不把所有未知结构定性为损坏。
