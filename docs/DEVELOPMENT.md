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
- 传统时辰按 96 刻制：一刻 15 分钟，每个时辰从“初刻”到“七刻”。例如 15:45 为申时三刻；23:00 为子时初刻。不模拟古代不同朝代的百刻制，不做真太阳时校正。
- 星座采用常见固定月日边界，属于日期标签，不用于精确占星星盘。
- 节气通过太阳视黄经低阶模型求解。节气“第几天”从交节所在北京时间日期起算，交节时刻有分钟级误差，不作为精密天文预报。
- 月相采用平均朔望月模型，仅作示意，不能保证精确朔望时刻。
- ISO 周数使用 ISO 周所属年份，避免元旦附近把上一年的第 53 周标成当年第 53 周。另提供包含元旦的一周为第 1 周的规则。
- 放假数据内置 2026 年兜底，展开日历或切换年份时按需联网更新并缓存；未知年份不臆测补班或假期。2026 年内置数据依据：[国办发明电〔2025〕7号](https://www.beijing.gov.cn/zhengce/zhengcefagui/202511/t20251104_4258873.html)。
- 背景滑杆调整内容衬底浓度，不承诺修改原生玻璃折射或任意模糊半径。辅助功能降低透明度时自动使用实色。

## 数据与隐私

无账户、无遥测，农历与时钟离线计算。节假日更新仅访问 `raw.githubusercontent.com/zbuzhi/calendar-holidays/main/` 下的索引和年度 JSON，不需要 GitHub Token，不上传小记和偏好。软件更新另外读取同仓库 `updates/appcast.xml` 和`zbuzhi/menubar-calendar` 的 GitHub Releases 安装包，默认每天检查；可在设置中关闭自动检查。不启用 Sparkle 系统信息采集。年度缓存保存在 `~/Library/Application Support/com.perpetualcalendar.mac/holidays/`；离线时继续使用内置或已缓存的数据。设置和小记保存在应用的 UserDefaults（bundle ID：`com.perpetualcalendar.mac`），小记以带版本号的 JSON 保存，支持标签、多条记录与完成状态，自动迁移并保留旧版数据。导出小记可用于备份，结构及升级约定见 [小记数据协议](NOTES.md)。清除偏好会影响已保存内容。

## 校验

提供无第三方依赖的检查程序，兼容未安装 XCTest 的 Command Line Tools 环境：

```sh
swift run --disable-sandbox CalendarCoreChecks
```

18 组检查覆盖 GitHub 共享索引、ETag 304、版本升级、SHA-256 校验、年度数据解码、异常日期、并发去重、未发布年份跨重启缓存、过期失败保留与退避、窄屏上下布局，以及农历春节换年、闰月、六行月历、星座边界、闰年与农历年长度、跨年 ISO 周、传统时辰刻、日期模板与可选段、节气日期、假期覆盖周末与未知年份、月相范围。

## 项目结构

- `Sources/CalendarCore`：历法、节气、月相、格式和假期计算。
- `Sources/PerpetualCalendar`：菜单栏生命周期、月历、图标、玻璃材质和设置。
- `Tests/CalendarCoreTests`：核心功能断言检查。
- `scripts/build-app.sh`：构建、打包、ad-hoc 签名。

后续可继续加入 Apple Developer ID 签名与公证，以及更高精度的天文历表。

### 本地检查与布局预览

```sh
./scripts/check.sh
# 用开发构建渲染应用自己的界面（不是桌面截图），输出浅色/深色月历、设置、格式编辑器与并排设置：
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

## 界面与更新检查

```sh
python3 Tests/check-interface.py
# 单独验证触摸板切月、回弹、惯性隔离、跨年边界与减少动态效果：
python3 Tests/check-interface.py --verify-month-paging
python3 Tests/check-software-updates.py <包含已签名 appcast.xml 的发布目录>
```

界面检查使用独立应用偏好域，通过系统应用启动流程取得正常窗口焦点；测试窗口与正式小记窗口一样保持失焦显示，追加编辑和切月检查等待实际界面状态完成。检查使用优化并去符号后的代码，失败时仍报告源码位置，并通过显式成功文件判断整套流程完成，避免把启动命令成功当作检查通过。覆盖菜单栏开关、设置入口与旧设置兼容；更新检查覆盖页内加载、结果与签名错误，不安装更新。

设置按外观、日历、时间、通用、更新分类。外观支持字体加粗；macOS 26 起可切换原生玻璃风格并调节主题染色。底部时钟默认显示时分秒和小字时辰，秒数使用平滑滚动过渡，并遵循系统减少动态效果设置。
