# 开发说明与历法口径

开源 macOS 菜单栏万年历，应用显示名称为「不知时日历」，GitHub 仓库名保留为 `menubar-calendar`。

[下载最新版](https://github.com/zbuzhi/menubar-calendar/releases/latest) · [源码仓库](https://github.com/zbuzhi/menubar-calendar) · [MIT 许可证](../LICENSE)

SwiftUI + AppKit 原生实现。支持 macOS 13 及以上；macOS 26 及以上使用原生 Liquid Glass，旧系统自动使用磨砂材质。默认构建包含 Apple Silicon（arm64）与 Intel（x86_64）的通用应用。开发时可使用 `./scripts/build-app.sh --native` 仅构建本机架构。

## 构建与运行

需要 macOS 和包含 Swift 的 Xcode Command Line Tools。软件更新依赖固定版本的 Sparkle 2.10.0，首次构建需联网下载。应用图标由仓库内 `scripts/make-icon.swift` 自动生成，无需下载额外素材。

```sh
./scripts/build-app.sh
open .build/local-app.noindex/不知时日历.app
```

第一次运行后，在顶部菜单栏点击日期。也可按 **Control + Option + Space** 展开或收起。应用不出现在 Dock 中，右键菜单栏入口可以复制时间、打开设置或退出。

### 更新本机已安装的应用

在项目根目录完成测试后运行以下命令。只构建双架构应用，保留现有发行目录。

```sh
./scripts/build-app.sh --app-only
swift scripts/install-local.swift
```

安装脚本仅更新 `/Applications/不知时日历.app`。它先核对应用标识、构建号、签名和架构，再将原应用压缩并校验，成功后原子替换 `.build/local-app.noindex/previous.zip`。相同应用包跳过安装，保留进程和已有备份。原先运行的日历会正常退出，保存草稿，原位替换后重开。原先未运行的应用保持关闭。脚本不读写个人小记和偏好文件。

开发时：

```sh
swift build --disable-sandbox
swift run --skip-build PerpetualCalendar --show
```

登录自启动使用 `SMAppService.mainApp`，需把 `.app` 保留在固定位置再开启。发行时建议签名、公证并安装到 Applications；本地构建仅做 ad-hoc 签名，不是经过公证的安装包。

## 项目名称与应用图标

项目对外名称为「不知时日历」，应用、菜单、导出文件与构建产物使用此名称。仓库路径、内部可执行文件 `PerpetualCalendar`、bundle ID `com.perpetualcalendar.mac` 及更新签名账户独立于展示名称，已有设置和小记继续沿用原数据域。

图标源文件为 `Resources/AppIcon.icon`，包含可编辑的 SVG 字标与图层设置；名称以上方小字「不知时」、下方大字「历」的中文排版表现，顶部短线与横向分隔线保留日历感，采用扁平实色设计。`scripts/build-icon.py` 使用 Xcode 26+ 的资源编译器生成系统图标资源及静态兼容图标，支持系统的浅色、深色与染色外观。关闭字标图层的玻璃特效，避免浮雕描边与强透明造成难辨认。没有引入第三方图形库。

无兼容资源编译器时，使用已导出的 `Resources/Branding/AppIcon.png` 生成 16—1024 像素的静态图标。可单独验证该路径：

```sh
python3 scripts/build-icon.py .build/static-brand.app --static-only
```

设计源变更后，应重新导出静态兼容 PNG 和 `docs/assets/logo.png`。资源编译按源文件与工具版本缓存，常规构建不重复渲染。原生图标格式见 [Apple Icon Composer](https://developer.apple.com/icon-composer/) 与 [创建应用图标](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer)。

## 0.1.8 更新

- 统一应用名称、菜单、设置、辅助功能描述、导出文件名和构建产物为「日历」。
- 后续发布安装包使用 `menubar-calendar-版本-universal.zip`；此前已签名安装包保持原样。
- 保留内部 Swift 模块名 `PerpetualCalendar`、bundle ID、更新签名和存储位置，继续读取现有设置与小记。
- 应用源码及安装包发布到 `zbuzhi/menubar-calendar`；节假日数据及兼容旧版的签名更新清单仍在 `zbuzhi/calendar-holidays`。

## 0.1.7 更新

- 设置新增独立“更新”分类，将软件版本更新与节假日数据更新分开。
- 主题色扩展为 12 种，新增靛青、雾玫、梅紫、鎏金、橄榄、石墨、古铜，并开放青碧。
- 使用独立的浅色文字、深色文字和选中底色；检查所有配色的文字对比度、半透明设置卡片在黑白背景下的对比度及选中日期的白字可读性。

## 0.1.6 更新

- 接入 Sparkle 软件更新：默认每天检查，支持关闭自动检查与手动检查，安装前由用户确认。
- 设置区分“软件更新”和“节假日数据更新”（0.1.7 起位于独立“更新”分类）；右键菜单可直接检查软件更新。
- 更新包与清单均进行 Ed25519 签名验证；私钥留在本机钥匙串，保留原有设置及小记。
- 安装包在本机生成，GitHub Releases 托管，发布流程见 [软件发布说明](RELEASING.md)。当前本地构建仍为 ad-hoc 签名，未经 Apple 公证。

## 0.1.5 更新

- 节假日更新切换为自维护公开仓库：https://github.com/zbuzhi/calendar-holidays ，不再请求 Timor 或 holiday-cn。
- 共用一个轻量索引，每 7 天检查，支持 ETag / Last-Modified 条件请求；年度文件仅在版本或校验值变化时下载。未发布年份不请求不存在的年度文件。
- 下载后校验 SHA-256、年份、版本、发布状态、日期和官方来源；异常或断网保留本地缓存。失败按 1 小时、6 小时、24 小时退避，尊重 Retry-After；手动刷新至少间隔 60 秒。
- 旧版缓存保留用于离线显示，并在首次使用时检查新数据源。年度索引和数据均跨重启缓存；请求只访问公开文件，不需要 GitHub Token。
- 仓库维护说明见 `calendar-holidays/README.md`，年度数据按国务院公开通知整理，非官方服务；MIT 许可随应用打包。

## 0.1.4 更新（历史）

- 收起整个月历时同步收起设置和小记编辑框，重新展开只显示月历。
- 根据当前屏幕可用空间选择左侧、右侧或下方，窄屏采用上下分区滚动，整个窗口保持在可见范围内。
- 接入 [Timor 免费节假日 API](https://timor.tech/api/holiday)，以 [holiday-cn](https://github.com/NateScarlet/holiday-cn) 公开年度 JSON 为备用源。按需整年请求；完整当年/下一年数据缓存 30 天，往年一年；未完整发布的年份缓存检查结果 7 天；网络失败按 1 小时、6 小时、24 小时退避，失败保留已有数据。
- 同一年并发查询合并，缓存原子写入本机并跨重启保留；手动刷新至少间隔 60 秒。过远未来年份不请求、不猜测安排。数据完整性检查通过后才用于工作日计算。
- 小记改成一天一条摘要，点击后编辑、保存或取消；编辑框固定日期，支持 ⌘Return 保存与导出备份。
- 默认打包 Universal 应用，最低 macOS 13；macOS 26 以前使用磨砂材质。已验证双架构编译，尚未在 Intel 实机上验收。

## 0.1.3 更新

- 设置统一为四个顶部分类，隐藏冗长说明，将详细规则和格式组合折叠，常用预设优先显示。
- 星座与节气图标大小改为 4—16 pt 滑杆；日期字号为 16 pt，载入异常尺寸时也会限制范围。
- 分类、分段选择、开关、主题色、年度历法切换使用统一弹性动效；滑杆支持拖动、键盘及辅助功能调整。
- 设置使用明暗主题专用的文字、选中态、卡片与衬底色；原生菜单和输入框同步 AppKit 外观，防止系统主题与应用主题相反时发生文字看不清。
- 强调文字按明暗主题分别配色；选中日期使用白字对比度达标的底色。核心检查增加图标范围与强调色对比度验证。

## 0.1.2 更新

- 液态玻璃改为原生 Clear 材质，降低背景遮罩浓度，通透度滑杆仍能在清透与易读之间调整。
- 日期悬停使用独立的原生跟踪层，不再在每次悬停时重算整个月历。单一玻璃滑块连续移动，换方向保留速度，并随速度轻微拉伸。
- 动画按屏幕刷新率计时，最高 120 Hz；停稳或移出后停止计时，遵循减少动态效果设置。
- 新增弹簧中途反向、60/120 Hz 与暂停恢复稳定性检查。

## 0.1.1 更新

- 点击齿轮在月历旁边展开设置，不再打开独立设置窗口；共用状态，修改即时生效。
- 自动选择有空间的一侧展开，优先保持月历原位；设置右上角关闭按钮只收起设置。Esc 先收起设置，再收起月历。
- 菜单栏容器改为透明无边框 NSPanel，月历和设置共用一层玻璃背景，移除 NSPopover 外壳及叠加的玻璃描边。
- 新增左右屏幕边缘、小屏幕及副屏的窗口定位检查。

## 已实现

- 中国农历、闰月、干支年与生肖、可选干支月日、常见公历/农历节日、二十四节气。
- 节日名称查询与月历使用同一张节日表。公历节日直接按月日定位，农历节日复用月份反查并排除闰月，除夕取春节前一天。查询腊八节时核对相邻两个农历年的腊月初八，按公历年份筛选。查询结果可为空或有两个日期，只有唯一结果允许回车直接前往。
- 1901—2100 年日期查询、年月跳转、周一起始/周日起始、年度缩略图。
- 中国大陆放假/补班标记、假期倒计时与按年缓存更新；未发布年份明确显示未知。
- 十二星座独立绘制图形，4—16 pt 滑杆、文字/图标/隐藏，星座与节气图标左右顺序可换。
- 单个图标居中，无图标时压缩日期行；可选详情关闭时面板同步缩短。
- 鼠标悬停滑块：关闭/轻柔/果冻，点击日期更新详情，尊重系统减少动态效果。
- 月历区域支持触摸板两指横滑：月历跟随手势移动，松手滑入相邻月份；短滑或取消时回弹，单次滑动只翻一月，惯性与纵向滚动不会连续翻月，遵循系统减少动态效果设置。
- 日期详情：节气和星座第几天、下一节气倒计时、周数与公历年内天数。
- 农历/公历年度进度切换，正确计算闰年、闰月年的长度。
- 月相示意与详情、支持彩色标签的小记、简单 Markdown 展示、自动保存，以及 PDF／Markdown／JSON 导出。
- 日期对比：天数、周数、已收录年份的工作日数，区间不含起始日。
- 底部实时时钟、传统时辰/刻数、点击复制日期时间、个人格式收藏。
- 菜单栏/底部时钟/默认复制格式独立配置：字段拖动排序、编辑/删除、自定义连接符、预设与实时预览。
- 跟随系统/浅色/深色，液态玻璃/磨砂/纯色，背景衬底滑杆、节气主题色、紧凑/舒适模式。
- 固定弹窗、登录时启动、休眠唤醒与跨日刷新。
- 设置按外观、日历、时间、通用、更新分类。外观支持字体加粗，macOS 26 起可切换原生玻璃风格并调节主题染色。底部时钟默认显示时分秒和小字时辰，秒数使用平滑滚动过渡，并遵循系统减少动态效果设置。

## 日期模板

字段用 `{}` 包围，其余内容原样输出。例如：

```text
{yyyy}-{MM}-{dd} {HH}:{mm}:{ss}
{yyyy} 年 {M} 月 {d} 日
{cnShortYear}.{cnMonth}.{cnDay}
{ganzhi}年{lunar} · {ke}
{MM}-{dd}｜{lunar}
{yyyy}-{MM}-{dd}[ · {term}]
```

最后一例中，可选方括号段在没有节气时连同分隔符一起隐藏。完整字段见设置里的“添加字段”。支持两位数字/不补零、中文年份/数字、12/24 小时、秒、干支、生肖、农历、星期、节气等。复制当前时间时在点击动作发生的瞬间重新取值；右键日期的复制使用选中日期，不拼接当前时分秒。

## 历法口径与数据限制

- 农历与时钟统一采用 `Asia/Shanghai`（北京时间），由 Foundation 中国历法计算农历。农历干支年于正月初一切换；干支月按节令交节换月，干支日按北京时间零点换日。
- 农历反查使用正月初一所在的公历年标识农历年，逐月读取系统月界，按公历支持范围裁剪首尾可选日。仅在系统返回第 0 日时，将该日认作初一并校正该农历月的后续日序。月界回归参照香港天文台 [2057 年历](https://www.hko.gov.hk/tc/gts/time/calendar/pdf/files/2057.pdf) 与 [2097 年历](https://www.hko.gov.hk/tc/gts/time/calendar/pdf/files/2097.pdf)。
- 传统时辰按 96 刻制：一刻 15 分钟，每个时辰从“初刻”到“七刻”。例如 15:45 为申时三刻；23:00 为子时初刻。不模拟古代不同朝代的百刻制，不做真太阳时校正。
- 星座采用常见固定月日边界，属于日期标签，不用于精确占星星盘。
- 1900 至 2101 年的节气使用离线星历预计算，含支持年份两端的相邻年。节气天数、数九和三伏按交节所在自然日起算。干支月按实际交节瞬间切换。界面与日历文件中的时刻取最接近的分钟，临近午夜时保留交节当天的 23:59，避免显示成次日。
- 节气总览复用月历的 `SolarTerms.events` 和 `surrounding`。以选中日期的公历年打开，每行两项。小寒前仍属于上一年冬至，按完整交节日期定位，避免同名节气跨年误选。短窗口滚动到选中行，切年和复制保持原日期。
- 数九沿用同一冬至日期，按北京时间自然日计算。冬至为一九第 1 天，第 81 天为九九第 9 天。月历只标每九首日，详情与 `{winterNine}` 显示每日进度。参见[中国气象报的数九说明](https://www.cma.gov.cn/ztbd/2023zt/jq/xz/202312/P020231222555038124257.pdf#page=1)。
- 三伏使用同一套节气和干支纪日。从夏至当天起数第三、第四个庚日进入初伏、中伏，从立秋当天起数第一个庚日进入末伏。初伏与末伏各 10 天，中伏 10 或 20 天。详情与 `{sanFu}` 显示每日进度。参见[三伏起止日期的计算规则](https://kjj.yingkou.gov.cn/008/20240704/831c2a81-183e-477d-b2c4-a8ce737d3493.html)和[立秋恰逢庚日的说明](https://www.xinhuanet.com/politics/2023-08/20/c_1129812382.htm)。
- 日期对比统计较早日期之后至较晚日期当日的工作日。日期推算从选中日期按指定方向计数，默认排除起点，推算 0 天始终返回原日期。工作日计算优先采用假期和补班记录，对比按从早到晚的顺序指出第一个缺失的年份，复制保留日期差及缺失说明。推算和查找按推算方向检查，缺少年度数据时禁用确认。结束年过远的对比不自动请求中间年份。
- 工作日推算超过 90 天时，在一年内最多跳过剩余目标数减一的自然日，使用同一套区间计数，遇时制切换回退逐日推算。日期搜索仅在校验通过时计算时令、节日等候选，长粘贴先去首尾空白，再按既有日期输入上限（48 个 UTF-8 字节）判断，绝不截取前缀作为日期。
- 年度导出根据正在浏览的总览行生成 `.ics`。按 [RFC 5545 的事件日期规则](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.6.1) 使用自然日和不包含的结束日。标识按类别与年份、段号或日期固定。文本[转义](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.11)后按 UTF-8 的[内容行规则](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.1)折行，含续行空格每行最多 75 字节。只写本机选定的文件，日程标为有空，不附加提醒。
- 月相按新月、上弦月、满月和下弦月的时刻所在自然日标注，其余日期按月相所在阶段命名。小窗从所选日开始列四次主月相，包含已经发生在所选日的事件。月龄从上一次新月计算，月面和亮面比例取所选日中午 12 点，忽略观测位置、月食和地形遮挡。若新月发生在当晚，正午月龄仍属于上一轮。
- ISO 周数使用 ISO 周所属年份，避免元旦附近把上一年的第 53 周标成当年第 53 周。另提供包含元旦的一周为第 1 周的规则。
- 放假调休内置 [2026 年安排](https://www.beijing.gov.cn/zhengce/zhengcefagui/202511/t20251104_4258873.html)与 [2027 年安排](https://gaj.wuhan.gov.cn/jmzx/gwyxx/202611/t20261106_2875651.html)。后者另对照[中国政府网假期表](https://english.www.gov.cn/policies/latestreleases/202611/06/content_WS6aed74dcc6d00ca5f9a0e22e.html)，7 段放假合计 29 天（含周末），5 天补班。打开日历和切年时按需更新，完整数据只覆盖对应年份。空记录、部分旧缓存与缺年索引不会抹掉内置表。假期合计只统计列出的假期，普通周末不单列。
- 背景滑杆调整内容衬底浓度，不承诺修改原生玻璃折射或任意模糊半径。辅助功能降低透明度时自动使用实色。

### 节气和月相的复核与更新

开发工具用 [Skyfield](https://rhodesmill.org/skyfield/planets.html) 和 [JPL DE440s 星历](https://ssd.jpl.nasa.gov/ftp/eph/planets/bsp/de440s.bsp) 求太阳视黄经每越过 15 度的时刻，生成 `Sources/CalendarCore/SolarTermEphemeris.swift`。应用内置计算所需的小型数据表，编译和运行均无需 Python、星历文件或联网。月历、节气总览、时令、跳转和导出共用同一组数据。

月相使用同一套星历和时标。按[日月视黄经差](https://rhodesmill.org/skyfield/almanac.html#phases-of-the-moon)经过 0°、90°、180°、270° 的时刻，生成 `Sources/CalendarCore/MoonEphemeris.swift`。每个节点保留时间戳和角速度，节点间用三次 Hermite 插值估算角度，再换算月面亮区比例。默认按发生日显示，时刻取最近一分钟，若跨日则保留实际日期的最后一分钟。本机对照 1901—2100 年 73,049 个正午的直接星历计算，亮面比例最大偏差约 0.4 个百分点。可查阅[香港天文台月相资料](https://www.hko.gov.hk/tc/gts/astronomy/Moon_Phase.htm)和[美国海军天文台时刻表](https://aa.usno.navy.mil/data/MoonPhases)。

1972 至 2026 年采用 UTC。更早及未来年份按 [Skyfield 内置时标](https://rhodesmill.org/skyfield/time.html) 中的 UT1 换算，展示时使用应用原有的 `Asia/Shanghai` 历史时区。实际地球自转及未来闰秒无法预知，接近午夜的远期节气可能有一天差别。例如 2084 年春分本版估算在 3 月 20 日零点后约半分钟，与[香港天文台 2084 年历](https://www.hko.gov.hk/tc/gts/time/calendar/pdf/files/2084.pdf)列出的 19 日不同。历史日期也可能因历书取整不同而有差别，如本版 1979 年大寒在 1 月 20 日 23:59 末段，[当年年历](https://www.hko.gov.hk/tc/gts/time/calendar/pdf/files/1979.pdf)列为 21 日。1951 年冬至则与[当年年历](https://www.hko.gov.hk/tc/gts/time/calendar/pdf/files/1951.pdf)的 12 月 23 日一致。

如需重新核对，使用装有 `skyfield==1.55` 的独立 Python 环境，指定已下载的原始 DE440s 文件。脚本先检查文件摘要，`--check` 只比对输出。更新星历、时标或已知闰秒范围时，复核跨日差异后再去掉 `--check` 生成新表。

```sh
python3 scripts/generate-ephemeris.py /path/to/de440s.bsp --check
# 仅检查月相时，可以单独生成对应的比对数据
python3 scripts/generate-ephemeris.py /path/to/de440s.bsp --only moon --check
./scripts/check.sh --verify-moon
python3 Tests/check-interface.py --verify-moon
./scripts/check.sh --verify-solar-terms --verify-season-schedules --verify-calendar-export
python3 Tests/check-interface.py --verify-solar-terms
```

## 数据与隐私

无账户、无遥测，农历与时钟离线计算。节假日更新仅访问 `raw.githubusercontent.com/zbuzhi/calendar-holidays/main/` 下的索引和年度 JSON，不需要 GitHub Token，不上传小记和偏好。软件更新另外读取同仓库 `updates/appcast.xml` 和`zbuzhi/menubar-calendar` 的 GitHub Releases 安装包，默认每天检查；可在设置中关闭自动检查。不启用 Sparkle 系统信息采集。年度缓存保存在 `~/Library/Application Support/com.perpetualcalendar.mac/holidays/`；离线时继续使用内置或已缓存的数据。设置和小记保存在应用的 UserDefaults（bundle ID：`com.perpetualcalendar.mac`），小记以带版本号的 JSON 保存，支持标签、多条记录与完成状态，自动迁移并保留旧版数据。导出小记可用于备份，结构及升级约定见 [小记数据协议](NOTES.md)。清除偏好会影响已保存内容。

## 校验

核心检查不依赖 XCTest，可在仅安装 Command Line Tools 的环境运行。覆盖历法、时令、工作日、假期数据、日期输入与显示、小记、年度日程导出及窗口布局。改动期间只运行受影响的组，所有改动就绪后再统一回归。命令见下方[定向检查与完整回归](#定向检查与完整回归)。

## 项目结构

- `Sources/CalendarCore`：历法、节气、月相、格式和假期计算。
- `Sources/PerpetualCalendar`：菜单栏生命周期、月历、图标、玻璃材质和设置。
- `Tests/CalendarCoreTests`：核心功能断言检查。
- `scripts/build-app.sh`：构建、打包、ad-hoc 签名。

后续可继续加入 Apple Developer ID 签名与公证，以及更高精度的天文历表。

### 本地检查与布局预览

```sh
# 用开发构建渲染应用内的浅色与深色月历、设置、格式编辑器与并排设置
swift run --disable-sandbox -c debug PerpetualCalendar --render-preview "$PWD/output/previews"
# 需要 release 优化级别的布局预览时，显式包含开发截图工具：
swift run --disable-sandbox -c release -Xswiftc -DCALENDAR_PREVIEWS PerpetualCalendar --render-preview "$PWD/output/previews-release"
# 重新生成代码绘制的图标：
swift scripts/make-icon.swift .build/AppIcon.iconset Resources/AppIcon.icns
```

默认 release 构建不包含 `PreviewRenderer`、截图场景或 `--render-preview` 入口；开发构建通过 `DEBUG` 保留该工具，release 预览需显式定义 `CALENDAR_PREVIEWS`。布局预览使用纯色背景，以便准确检查文字与间距；真实玻璃效果需要在桌面运行时查看。当前已通过核心检查、release 构建及签名校验，并核对了原生界面渲染；桌面截图接口超时，因此尚未完成全部鼠标交互、登录自启及旧系统的实机验证。

## README 配图

主图与动图使用实际原生界面组件、独立偏好域与示例日期生成。仅用于演示，不读取真实小记。演示采用纯色主题。

在 macOS 上安装 Pillow 后运行：

```sh
python3 scripts/render-readme-media.py
```

输出为 `docs/assets/hero.png` 与 `docs/assets/demo.gif`，中间帧存放于 `.build/readme-frames/`。脚本会编译独立的演示程序，展示日期悬停、主题色、深浅主题与显示开关。若只重新压缩现有帧，可添加 `--skip-render`。

## 定向检查与完整回归

`--list` 列出可选组。按改动范围选择一组或多组，重复名称只执行一次，按首次出现顺序运行。参数有误会在开始任何场景之前退出。界面组使用同一份优化构建，各自启动独立进程。

```sh
./scripts/check.sh --list
python3 Tests/check-interface.py --list

# 改动数九、三伏日期
./scripts/check.sh --verify-season-schedules --verify-season-days --verify-season-span
python3 Tests/check-interface.py --verify-season-endpoints --verify-season-days --verify-season-span

# 改动菜单栏数九与三伏样式
./scripts/check.sh --verify-season-menu
python3 Tests/check-interface.py --verify-season-menu

# 改动月历、年历与日期详情的前景色
./scripts/check.sh --verify-calendar-colors
python3 Tests/check-interface.py --verify-calendar-colors

# 总览之间切换时的窗口和焦点，单个总览仍用对应专项
python3 Tests/check-interface.py --verify-overviews

# 改动假期起止日和补班的输入查询
./scripts/check.sh --verify-holiday-input
python3 Tests/check-interface.py --verify-holiday-input

# 改动放假倒计时与补班入口
./scripts/check.sh --verify-break-countdown
python3 Tests/check-interface.py --verify-holiday-plan

# 只改了假期总览的点击区域
python3 Tests/check-interface.py --verify-holiday-endpoints

# 只检查两个软件更新场景
python3 Tests/check-software-updates.py dist/releases/app-v0.3.0 --case available --case inline-current
```

全部改动完成后，不传分组参数进行完整回归。更新检查需将示例目录替换为对应构建号且含已签名 `appcast.xml` 的目录。

```sh
./scripts/check.sh
python3 Tests/check-interface.py
./scripts/check-note-editor.sh
python3 -m unittest discover -s Tests -p 'test_*.py'
python3 Tests/check-software-updates.py dist/releases/app-v0.3.0
```

界面检查使用独立偏好域，通过正常启动流程获取窗口焦点，等待实际界面变化。无参数时按主界面、总览浮层、便捷功能、小记窗口交接分四个进程执行。检查失败时保留源码位置，只有独立进程明确写入成功标志才算通过。

更新检查优先读取 `./scripts/build-app.sh --app-only` 生成的本地应用，兼容原有 `dist` 构建目录。`--case` 可重复指定，通过 `--help` 查看全部场景。仅 `remote` 读取公开更新源，其余在本机运行。检查过程不会安装更新或发布版本。
