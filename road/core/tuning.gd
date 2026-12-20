extends RefCounted
## 新道路引擎的全局可校准数值。见 docs/road/README.md “数值可校准”。
## 标注“待校准”的数值需对照 CS1 实测修订。

## 吸附（04 §3.2）
const SNAP_NODE_MIN := 6.0          # 节点吸附最小半径 m
const SNAP_SCREEN_PX := 24.0        # 屏幕空间放宽半径 px
const SNAP_GUIDE := 3.0             # 导向线吸附距离 m
const SNAP_ANGLE_TOL_DEG := 5.0     # 角度吸附容差（待校准）
const SNAP_LENGTH_UNIT := 8.0       # 长度吸附单位 m（1 格）
const GUIDE_RANGE := 400.0          # 导向线最远作用距离 m

## 标高与形态（04 §3.3、E-02）
const ELEVATION_STEPS := [1.0, 3.0, 6.0, 12.0]
const ELEVATION_STEP_DEFAULT := 12.0  # 待校准
const ELEVATION_MIN := -36.0        # 隧道最低深度 m
const ELEVATION_MAX := 60.0
const ELEVATED_MIN := 3.0           # 离地 ≥ 此值自动高架
const BRIDGE_AUTO_MIN := 44.0       # 离地 ≥ 此值自动桥梁（大跨）
const TUNNEL_MIN := 3.0             # 低于地面 ≥ 此值自动隧道
const PILLAR_MIN := 4.0             # 离地 ≥ 此值放桥墩
const PILLAR_SPACING := 48.0
const BRIDGE_PILLAR_SPACING := 80.0
const PORTAL_CLEARANCE := 0.8       # 门式墩立柱距下层路面外缘最小净距 m
const PORTAL_MAX_HALF := 28.0       # 门式墩单侧最大外扩 m

## 平行路与环岛（04 §3.7、§3.8）
const PARALLEL_GAPS := [0.0, 2.0, 4.0, 8.0, 16.0]
const PARALLEL_GAP_DEFAULT := 2.0
const ROUNDABOUT_MIN := 24.0
const ROUNDABOUT_MAX := 120.0
const ROUNDABOUT_STEP := 4.0
const ROUNDABOUT_DEFAULT := 40.0

## 交叉与重叠（03 §4、§5）
const SAME_LEVEL_DY := 1.0
const CLEARANCE := 6.0              # 立交最小高差（待校准）
const MERGE_RADIUS := 4.0
const OVERLAP_TOLERANCE := 0.5

## 路口（03 §2）
const MIN_JUNCTION_TRIM := 2.0
const MIDDLE_ANGLE_DEG := 175.0
const CORNER_FADE_START_DEG := 120.0  # 夹角超过此值转角余量开始衰减
const CORNER_FADE_END_DEG := 165.0

## 网格（03 §3）
const SAMPLE_STEP := 2.0
const CHUNK_SIZE := 128.0
const CURB_HEIGHT := 0.2
const DASH_ON := 6.0
const DASH_OFF := 9.0
const LINE_WIDTH := 0.15

## 数据（02）
const HISTORY_LIMIT := 256
const MAX_COORD := 16000.0
const UNIT := 8.0
