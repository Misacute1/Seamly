<div align="center">

<img src="Sources/Assets.xcassets/BrandIcon.imageset/brand-transparent.png" width="160" alt="Seamly 图标">

# Seamly

**把一串连续截图，一键拼成一张完整的长图。**

原图画质 · 无缝对齐 · 无广告 · 无水印 · 全部本机处理

[![版本](https://img.shields.io/badge/%E7%89%88%E6%9C%AC-2.2%20(build%2050)-7ab8e6?style=flat-square)](https://github.com/Misacute1/Seamly/releases/tag/v2.2)
[![系统](https://img.shields.io/badge/iOS-26.0%2B-9fd0f2?style=flat-square)](#安装)
[![Bundle ID](https://img.shields.io/badge/Bundle%20ID-com.seamly.yeye-bfe3f7?style=flat-square)](#安装)
[![安装包](https://img.shields.io/badge/IPA-%E6%9C%AA%E7%AD%BE%E5%90%8D-e8f4fc?style=flat-square)](#安装)

[下载正式版 Seamly.ipa](https://github.com/Misacute1/Seamly/releases/download/v2.2/Seamly.ipa) · [使用说明](#使用说明) · [URL 调用](#url-调用) · [快捷指令与控制中心](#快捷指令与控制中心) · [常见问题](#常见问题)

</div>

---

Seamly 会自动找到你最近截的一批截图，识别相邻两张之间重叠的内容，
把它们无缝对齐拼成一张长图。识别与拼接全部在本机完成，不上传任何图片。

## 功能亮点

|  |  |
| :--- | :--- |
| **一键同批拼接** | 自动识别最近一批截图（相邻间隔 60 秒（一分钟）内、尺寸一致，2–20 张），点一下直接合成，不用逐张挑。 |
| **重叠自动对齐** | 灰度 + 边缘双通道匹配，自动排除状态栏、顶栏、底栏等固定区域；浅色列表、深色界面、重复行内容都能可靠找重叠。 |
| **自动折断** | 批次里混入不连续、不同内容的截图时，自动识别断点并折断，只拼最近的连续段，不硬拼、不整批失败。 |
| **拼错了会拒绝** | 顺序不对、没有可靠重叠时明确报错，不会硬拼出一张错位的图。 |
| **原图画质输出** | 按原图像素拼接，支持 PNG / JPG 输出切换，不压缩、不加水印。 |
| **全屏沉浸预览** | 批次预览、拼接结果、历史详情都是图片铺满整屏，浮层按钮悬浮其上；长图宽铺纵向滚动，可缩放，单击显隐浮层。 |
| **历史记录** | 拼好的长图都留在历史记录里，图库式网格浏览，可搜索、保存到照片、分享、删除。 |
| **液态玻璃界面** | iOS 26 原生 Liquid Glass 材质，清透浮层、流畅动画，白色基调。 |
| **URL 与快捷指令调用** | 支持 URL Scheme 自动拼接，可绑控制中心一键触发（见下文专章）。 |
| **接缝手动微调** | 自动对齐不满意时，点「接缝调整」卡片展开大滑杆，拖动实时预览、加减按钮细调，保存分享用调整后的结果。 |
| **四卡工具区** | 首页工具 2×2 排布：手动选图、接缝调整、快捷指令、拼图设置；快捷指令卡可一键复制调用地址，选图卡右下角刷新图标清除重选。 |

## 安装方式

发布页提供的 IPA **未签名**，不能直接安装，请任选一种方式：

| 方式 | 说明 |
| --- | --- |
| 自签安装 | 用你自己的签名工具（SideStore、AltStore、Gnoix 自签等）签名后装到桌面。原生安装后快捷指令可直接搜到「拼接最近截图」动作。 |
| LiveContainer 容器 | 把 IPA 导入 LiveContainer 运行，不占自签名额。 |
| Gnoix 容器 | 把 IPA 导入 Gnoix 的沙盒容器运行，不占自签名额。 |

首次打开请允许**照片权限**：一键同批靠它找最近的截图，保存长图也需要它。拒绝授权时仍可手动选图拼接。


## 2.2 更新

- 拼图优化与自动断段：混入不相关截图时自动折断，只拼最近连续段
- 同批截图间隔调整为 60 秒，超一分钟自动分批
- 橡皮擦删除的图片刷新后不再出现
- 包内版本对齐 2.2（build 50）

## 2.1 更新

- 首页底部 GitHub / QQ 两个跳转按钮
- 「最近一批」选取 + 橡皮擦：长按图片或点「选取」多选，点橡皮擦快速清除选中；点击仍为全屏预览
- 包体压缩：IPA 从约 2.9 MB 压到约 1.5 MB


### Seal 签名安装（原生安装）

用 Seal 签名安装 Seamly.ipa 后是原生安装：快捷指令里可直接搜「拼接最近截图」动作（AppIntent，不打开 App 直接拼好存相册），也可新建快捷指令用「URL」+「打开 URL」拉起 `seamly://auto-stitch` 自动拼接，再绑控制中心。

Gnoix / LiveContainer 容器安装则用容器地址：`gnoix://livecontainer-launch?bundle-id=com.seamly.yeye&open-url=c2VhbWx5Oi8vYXV0by1zdGl0Y2g=`

## 使用说明

### 一键拼接（推荐）

1. 连续截几张图，每张往下滚一点、和上一张留一点重叠。
2. 打开「Seamly」，首页会自动列出最近一批截图并标好时间。
3. 点一键合成，等进度走完，长图直接全屏预览。
4. 点「保存到照片」存进相册，或点「分享」发出去。

### 手动选图

自动批次不对时，点手动选择，自己挑图；选满后自动合成。长按可以调整顺序，顺序必须是从上到下。

### 批次预览

合成前点批次里的任意一张，全屏查看，左右滑动翻页（顶部显示「截图 x / y」），确认顺序和内容无误再拼。

### 历史记录

打开历史记录，所有拼好的长图都在这里：点开全屏预览，底部全透玻璃按钮可保存、分享、删除；支持搜索。

### 小提示

- 截图时每张留 1/4 到 1/3 的重叠，拼接最稳。
- 滚动过程中有动画、视频、悬浮按钮遮挡的区域可能影响对齐，尽量在页面静止时截图。
- 输出格式在右上角菜单里切换 PNG / JPG；要最清晰选 PNG。

---

## URL 调用

Seamly 注册了 URL Scheme，可以被快捷指令、控制中心、其他 App 直接调用自动拼接。

### 1. 软件自身调用

```
seamly://auto-stitch
```

打开 Seamly 并立即自动拼接最近一批截图，拼完自动存入相册并发送通知，界面只有进度与结果，不用手动点任何按钮。

适用场景：Seamly 已原生安装在桌面时，在快捷指令里用「打开 URL」动作填这个地址即可。

### 2. 在 Gnoix 容器内调用

Seamly 装在 Gnoix 沙盒容器里时，系统不认识容器内的软件，要经 Gnoix 宿主拉起：

```
gnoix://livecontainer-launch?bundle-id=com.seamly.yeye&open-url=c2VhbWx5Oi8vYXV0by1zdGl0Y2g=
```

其中 `open-url` 的值是 `seamly://auto-stitch` 的 Base64 编码，Gnoix 拉起 Seamly 后会把这个地址透传给它，Seamly 随即自动拼接、存相册、发通知。

### 3. 在 LiveContainer 容器内调用

Seamly 装在 LiveContainer 里时，用 LiveContainer 的拉起地址：

```
livecontainer://livecontainer-launch?bundle-name=com.seamly.yeye&open-url=c2VhbWx5Oi8vYXV0by1zdGl0Y2g=
```

`open-url` 同样是 `seamly://auto-stitch` 的 Base64 编码，原理与 Gnoix 相同。

> **限制说明**：容器内调用会跳转拉起容器再自动拼接，拼完存相册并通知；它不是真后台静默执行——容器里的软件（guest）不被系统登记，无法在后台被直接唤醒。这是 iOS 的系统限制，不是软件没写。

---

## 快捷指令与控制中心

### 原生安装：直接搜动作（真后台）

Seamly 自签装到桌面后，打开「快捷指令」App，新建快捷指令时搜索「Seamly」，能直接添加 **「拼接最近截图」** 动作。该动作不在前台打开软件，后台拼完存相册并通知，可绑控制中心控件、Siri 或自动化。

### 容器内：手动建快捷指令绑控制中心

容器 guest 的动作不会出现在快捷指令搜索里（系统限制），请手动建一个：

1. 打开「快捷指令」，新建快捷指令，命名「拼接截图」。
2. 搜索并添加 **URL** 动作，把上面对应容器的调用地址整条粘贴进去。
3. 再添加 **打开 URL** 动作（它会自动接上一步的地址）。
4. 点运行测试：应跳转拉起容器，Seamly 自动拼接并存相册。
5. 下拉打开控制中心，长按空白处点「+」，添加「快捷指令」控件，绑定刚建的「拼接截图」。

以后截完图，下拉控制中心点一下即可。

---

## 常见问题

<details>
<summary><b>提示没有找到可靠重叠？</b></summary>

多半是两张截图重叠太少、顺序反了，或中间隔了别的图。重新截一遍，每张留 1/4 以上重叠、从上往下截。

</details>

<details>
<summary><b>一键同批没找到我的截图？</b></summary>

确认已给照片权限；同批要求相邻截图间隔在 60 秒（一分钟）内且尺寸一致，隔太久或混了别的尺寸会被分开，这时用手动选图。

</details>

<details>
<summary><b>快捷指令里搜不到 Seamly 动作？</b></summary>

说明 Seamly 装在容器里。容器 guest 的 AppIntent 不会被系统登记，搜不到是正常现象，请按上文手动建快捷指令用 URL 调用；想要搜动作的真后台体验，需自签原生安装。

</details>

<details>
<summary><b>点控制中心控件会跳转，能不能不跳转？</b></summary>

容器内不能，guest 必须被拉到前台才能运行；原生安装用「拼接最近截图」动作则可真后台不跳转。

</details>

<details>
<summary><b>拼好的图存在哪？</b></summary>

自动拼接与手动保存都会存入系统相册，同时留在 App 内历史记录里。

</details>

<details>
<summary><b>图片会上传吗？</b></summary>

不会。识别、拼接全部在本机完成。

---

</details>

## 版本说明

**2.2 正式版（build 50）**

- 正式更名 **Seamly**，Bundle ID `com.seamly.yeye`，全新白底蓝白液态玻璃图标。

- 一键同批拼接、手动选图、批次全屏预览、历史记录、保存与分享功能完整。
- 预览三处（批次 / 结果 / 历史）真正全屏铺满，无黑边内缩；底部操作条全透液态玻璃。
- 首页四卡工具区定版（手动选图 / 接缝调整 / 快捷指令 / 拼图设置），接缝大滑杆实时微调，快捷指令卡一键复制调用地址。
- URL 调用三条路径定版：自身 `seamly://auto-stitch`、Gnoix 容器、LiveContainer 容器；原生安装支持快捷指令「拼接最近截图」动作。
- 拼接算法：灰度 + 边缘双通道、固定栏自动排除、不可靠时拒绝拼接。

## 从源码构建

需要 XcodeGen 生成工程：

```bash
xcodegen generate
open Seamly.xcodeproj
```

Bundle ID 为 `com.seamly.yeye`，最低系统 iOS 26.0。仓库的 GitHub Actions 会在推送时云构建未签名 IPA 并上传为构建产物。

---

<div align="center">

*Seamly —— 截多少，拼多长。*

</div>
