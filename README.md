# 修图工具（原生 iOS App）

一个普通修图 App：加文字、换字、涂抹、马赛克、裁剪、调色，保存到相册或分享导出。
全部处理都在手机本地完成，不联网、不上传照片。

- 部署目标 **iOS 15.0**，iPhone 13（出厂 iOS 15）及以后机型都能装
- 不需要 Apple 开发者账号、不需要证书：用 GitHub Actions 在云端 Mac 上编译出
  未签名 IPA，再用**巨魔（TrollStore）**安装，装好后不会像免费自签那样 7 天过期
- 工程由 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 生成，没有手写的 `.xcodeproj`

## 功能

| 功能 | 说明 |
| --- | --- |
| 选图 | 从相册选一张（PHPicker，选图本身不需要相册权限） |
| 文字 | 添加文字，改内容/颜色/字号，手指拖动位置，可删除 |
| 换字 | 拖框框住普通图片里的旧文字，松手自动用框边缘采样的背景色（上下渐变）盖住，再输入新文字居中放回，字号按框高估算、颜色默认取原文字墨色；填充色可手动微调或恢复自动采样，新文字之后可像普通文字一样拖动/改色/改字号/删除 |
| 涂抹 | 画笔涂抹，可选颜色和粗细 |
| 马赛克 | 马赛克笔涂抹遮挡，可调笔宽 |
| 裁剪 | 拖动四角调整范围、拖框内移动，点「应用裁剪」生效；之前加的文字/涂抹会跟着换算坐标，不错位 |
| 调色 | 亮度 / 对比度 / 饱和度滑杆，可一键重置 |
| 撤销 | 左上角撤销按钮，支持多步 |
| 保存/分享 | 保存到相册，或走系统分享面板导出。导出按原图分辨率合成 |

## 怎么拿到 IPA（GitHub Actions 自动编译）

你不需要 Mac，也不需要装 Xcode，编译在 GitHub 的 macOS 机器上完成。

### 1. 建仓库并推送代码

1. 登录 GitHub，新建一个仓库（Public 或 Private 都行；Private 仓库每月有免费的
   Actions 分钟数，编译一次约几分钟，够用）。
2. 在 Windows 上把本工程推上去。用 Git 命令行（先装 [Git for Windows](https://git-scm.com/download/win)）：

   ```powershell
   cd photo-editor-ios
   git init
   git add .
   git commit -m "PhotoEditor"
   git branch -M main
   git remote add origin https://github.com/<你的用户名>/<仓库名>.git
   git push -u origin main
   ```

   也可以用 GitHub Desktop 图形界面完成同样的事。
   注意 `.github/workflows/build-ipa.yml` 必须一起推上去（`git add .` 会包含它），
   这是自动编译的配置文件；用网页版「Upload files」拖拽上传时隐藏文件夹容易漏，
   推荐用 Git 推送。

### 2. 等 Actions 编译完，下载 IPA

1. push 后打开仓库页面，点上方的 **Actions** 标签，能看到一条
   **Build IPA** 正在运行（黄色圆点），等它变成绿色对勾。
   也可以在 Actions 页面手动点 **Run workflow** 重新编译。
2. 点进那次运行记录，页面底部 **Artifacts** 里有 `PhotoEditor-IPA`，点它下载。
3. 下载下来是一个 zip，解压后里面就是 `PhotoEditor.ipa`。

如果 Actions 失败（红色叉），点进去看是哪一步报错，把日志发回来排查即可。

### 3. 用巨魔安装

1. 把 `PhotoEditor.ipa` 传到装了巨魔的那台手机上（微信文件传输、AirDrop、
   数据线、网盘都行）。
2. 在手机上点开这个 IPA 文件，选「用巨魔（TrollStore）打开」；
   或者先打开巨魔，点右上角 **+** → **Install IPA**，再选这个文件。
3. 巨魔会完成伪签并安装，桌面上出现「修图工具」图标，点开就能用。
4. 以后更新版本：重新 push 代码 → Actions 出新 IPA → 巨魔里覆盖安装即可，
   不用先卸载。

## 权限说明

- **选图**：用系统 PHPicker 选图，在独立进程里运行，App 拿不到你的整个相册，
  也不需要授权。
- **保存到相册**：第一次点「保存」时会弹授权框，问的是「添加照片」权限
  （只写不读）。点允许即可；如果误点了拒绝，去
  「设置 → 隐私与安全性 → 照片 → 修图工具」改成允许添加。
- App 不申请网络、定位、通讯录等任何其他权限。

## 工程结构

```
photo-editor-ios/
├── project.yml                        # XcodeGen 工程定义（改配置改这里）
├── .github/workflows/build-ipa.yml    # GitHub Actions：编译 + 打包 IPA
├── README.md
└── PhotoEditor/
    ├── PhotoEditorApp.swift           # App 入口
    ├── ContentView.swift              # 主界面：画布、工具栏、各工具面板
    ├── EditorViewModel.swift          # 状态、撤销、导出合成、保存相册
    ├── CanvasOverlay.swift            # 笔迹层、可拖文字、裁剪框
    ├── Models.swift                   # 工具/文字/笔迹/调色数据模型
    ├── ImageProcessing.swift          # CoreImage 调色、马赛克、裁剪、方向归一化
    ├── PhotoPicker.swift              # PHPicker 选图 + 分享面板包装
    └── Assets.xcassets/               # App 图标
```

## 技术说明

- SwiftUI 界面，部署目标 iOS 15.0，所以选图用 `PHPickerViewController`
  （iOS 14+）而不是 iOS 16 才有的 `PhotosPicker`。
- 文字位置、笔迹点、笔宽、字号都用**相对坐标**存储（占图片宽高的比例），
  显示时乘显示尺寸、导出时乘原图尺寸，所以导出是原图分辨率且不错位。
- 调色预览用缩小图（最长边 1600px）保证滑杆流畅；导出时对原图全分辨率处理。
- 编译时 `CODE_SIGNING_ALLOWED=NO` 无签名出包，打包成标准 `Payload/*.app`
  结构的 IPA，并用 `ldid -S` 做 adhoc 伪签，巨魔安装时再完成最终签名处理。
- `Info.plist` 由 Xcode 自动生成（`GENERATE_INFOPLIST_FILE`），相册权限文案
  写在 `project.yml` 的 `INFOPLIST_KEY_*` 里。

## 本地编译（可选，有 Mac 时）

```bash
brew install xcodegen
xcodegen generate
open PhotoEditor.xcodeproj
```

在 Xcode 里选自己的签名团队即可真机运行；只想出巨魔 IPA 的话用上面的
Actions 流程就行，不需要这一步。
