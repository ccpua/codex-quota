# 青禾 · Blender 站姿建模草稿

`Qinghe-standing.blend` 是可旋转、可编辑的完整 Blender 场景，包括网格、材质、发丝、镜头和灯光。不引用原始参考照片或外部纹理。当前是外观草稿，未接入运行时构建，不包含骨骼、跳舞、联网状态或胸口额度，不替换已安装的桌面浮窗。

在本目录重跑渲染时，使用临时输出目录，避免覆盖美术源文件：

```sh
QH_OUTPUT="$(mktemp -d)" QH_VIEW=portrait,front,left,back,groom blender -b --factory-startup --python build_qinghe.py
```

打开草稿：在 Blender 中选择 **File → Open**，打开 `Qinghe-standing.blend`。五个命名相机用于正面、左侧、背面、人像和发丝检查。
