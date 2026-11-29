import 'dart:ui' as ui;

import 'package:alisten/shared/ui/desktop_platform.dart';
import 'package:flutter/widgets.dart';

/// 铺满页面的渐变。
///
/// 桌面上只在大小、像素密度或渐变变了时画成一张图，之后每帧只贴这张图：页面上
/// 的动画让整页每帧重新合成时，全屏渐变每帧都要重算一遍，在没有显卡、靠软件
/// 渲染的电脑上这一项比整页其他内容加起来还贵。图按设备像素画，抖动和颜色与直接
/// 画渐变相同。手机的渲染器贴一张全屏图并不比算渐变省，照旧直接画。
class PageGradient extends StatelessWidget {
  const PageGradient({required this.gradient, super.key});

  final Gradient gradient;

  @override
  Widget build(BuildContext context) => isDesktopPlatform
      ? _StillGradient(gradient: gradient)
      : DecoratedBox(decoration: BoxDecoration(gradient: gradient));
}

class _StillGradient extends LeafRenderObjectWidget {
  const _StillGradient({required this.gradient});

  final Gradient gradient;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderStillGradient(
    gradient: gradient,
    pixelRatio: MediaQuery.devicePixelRatioOf(context),
    textDirection: Directionality.maybeOf(context),
  );

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderStillGradient)
      ..gradient = gradient
      ..pixelRatio = MediaQuery.devicePixelRatioOf(context)
      ..textDirection = Directionality.maybeOf(context);
  }
}

class _RenderStillGradient extends RenderBox {
  _RenderStillGradient({
    required this._gradient,
    required this._pixelRatio,
    required this._textDirection,
  });

  Gradient _gradient;
  set gradient(Gradient value) {
    if (value == _gradient) return;
    _gradient = value;
    markNeedsPaint();
  }

  double _pixelRatio;
  set pixelRatio(double value) {
    if (value == _pixelRatio) return;
    _pixelRatio = value;
    markNeedsPaint();
  }

  TextDirection? _textDirection;
  set textDirection(TextDirection? value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsPaint();
  }

  ui.Image? _image;
  Object? _imageKey;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  // 与它替代的 DecoratedBox 一样接住落在上面的点按。
  @override
  bool hitTestSelf(Offset position) => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    final image = _imageFor(size);
    context.canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      offset & size,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  ui.Image _imageFor(Size size) {
    final key = (size, _pixelRatio, _gradient, _textDirection);
    final cached = _image;
    if (cached != null && key == _imageKey) return cached;
    final width = (size.width * _pixelRatio).ceil();
    final height = (size.height * _pixelRatio).ceil();
    final area = Offset.zero & size;
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..scale(width / size.width, height / size.height)
      ..drawRect(
        area,
        Paint()
          ..shader = _gradient.createShader(
            area,
            textDirection: _textDirection,
          ),
      );
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();
    cached?.dispose();
    _image = image;
    _imageKey = key;
    return image;
  }

  @override
  void dispose() {
    _image?.dispose();
    _image = null;
    super.dispose();
  }
}
