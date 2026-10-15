# 应用图标

`app-icon.svg` 为桌面、iOS 和 Android 的共同源图，由用户提供。
生成资源已提交，正常构建不需要额外依赖。

在 macOS 安装 ImageMagick 后可重新生成（SVG 由 resvg 渲染，保留渐变与阴影）：

```sh
npm install --prefix /tmp/questrace-icon-tools --no-audit --no-fund @resvg/resvg-js
NODE_PATH=/tmp/questrace-icon-tools/node_modules node scripts/generate-icons.mjs
```

桌面保留原图透明圆角；iOS 使用不透明方形背景并由系统裁切；Android 8+
使用独立背景及留有安全边距的前景，以适配启动器遮罩。
