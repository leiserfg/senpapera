import 'dart:typed_data';

import 'package:crop_your_image/crop_your_image.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../models/local_document.dart';

class CropPageEdit {
  const CropPageEdit({required this.imageBytes, required this.bounds});

  final Uint8List imageBytes;
  final CropBounds bounds;
}

class PageCropScreen extends StatefulWidget {
  const PageCropScreen({
    required this.imageBytes,
    required this.rotationDegrees,
    this.initialBounds,
    super.key,
  });

  final Uint8List imageBytes;
  final int rotationDegrees;
  final CropBounds? initialBounds;

  @override
  State<PageCropScreen> createState() => _PageCropScreenState();
}

class _PageCropScreenState extends State<PageCropScreen> {
  final CropController _controller = CropController();
  Uint8List? _imageBytes;
  img.Image? _decodedOriginal;
  Rect? _cropArea;
  bool _ready = false;
  bool _cropping = false;
  String? _error;

  int get _rotation => ((widget.rotationDegrees % 360) + 360) % 360;

  @override
  void initState() {
    super.initState();
    _prepareImage();
  }

  Future<void> _prepareImage() async {
    try {
      final decoded = img.decodeImage(widget.imageBytes);
      if (decoded == null) {
        throw const FormatException('Could not decode page image.');
      }
      _decodedOriginal = decoded;
      final oriented = _rotation == 0
          ? decoded
          : img.copyRotate(decoded, angle: _rotation);
      final bytes = _rotation == 0
          ? widget.imageBytes
          : Uint8List.fromList(img.encodePng(oriented));
      final initialBounds = widget.initialBounds;
      if (initialBounds != null) {
        _cropArea = _toOrientedRect(
          initialBounds,
          decoded.width.toDouble(),
          decoded.height.toDouble(),
          _rotation,
        );
      }
      if (mounted) setState(() => _imageBytes = bytes);
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not prepare page image: $error');
      }
    }
  }

  void _applyCrop(CropResult result) {
    switch (result) {
      case CropSuccess(:final croppedImage):
        final decodedOriginal = _decodedOriginal;
        final orientedArea = _cropArea;
        if (decodedOriginal == null || orientedArea == null) {
          setState(() {
            _cropping = false;
            _error = 'The crop rectangle was not ready. Try again.';
          });
          return;
        }
        final originalArea = _toOriginalRect(
          orientedArea,
          decodedOriginal.width.toDouble(),
          decodedOriginal.height.toDouble(),
          _rotation,
        );
        final cropBytes = _rotation == 0
            ? croppedImage
            : _rotateCroppedImageBack(croppedImage);
        Navigator.of(context).pop(
          CropPageEdit(
            imageBytes: cropBytes,
            bounds: CropBounds(
              left: originalArea.left,
              top: originalArea.top,
              width: originalArea.width,
              height: originalArea.height,
            ),
          ),
        );
      case CropFailure(:final cause):
        setState(() {
          _cropping = false;
          _error = 'Could not crop page: $cause';
        });
    }
  }

  Uint8List _rotateCroppedImageBack(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) throw const FormatException('Could not decode crop.');
    final upright = img.copyRotate(decoded, angle: 360 - _rotation);
    return Uint8List.fromList(img.encodePng(upright));
  }

  Rect _toOrientedRect(
    CropBounds area,
    double width,
    double height,
    int rotation,
  ) {
    return switch (rotation) {
      90 => Rect.fromLTWH(
        height - area.top - area.height,
        area.left,
        area.height,
        area.width,
      ),
      180 => Rect.fromLTWH(
        width - area.left - area.width,
        height - area.top - area.height,
        area.width,
        area.height,
      ),
      270 => Rect.fromLTWH(
        area.top,
        width - area.left - area.width,
        area.height,
        area.width,
      ),
      _ => Rect.fromLTWH(area.left, area.top, area.width, area.height),
    };
  }

  Rect _toOriginalRect(Rect area, double width, double height, int rotation) {
    return switch (rotation) {
      90 => Rect.fromLTWH(
        area.top,
        height - area.left - area.width,
        area.height,
        area.width,
      ),
      180 => Rect.fromLTWH(
        width - area.left - area.width,
        height - area.top - area.height,
        area.width,
        area.height,
      ),
      270 => Rect.fromLTWH(
        width - area.top - area.height,
        area.left,
        area.height,
        area.width,
      ),
      _ => area,
    };
  }

  @override
  Widget build(BuildContext context) {
    final imageBytes = _imageBytes;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Crop page'),
        actions: [
          TextButton(
            onPressed: imageBytes == null || !_ready || _cropping
                ? null
                : () {
                    setState(() {
                      _cropping = true;
                      _error = null;
                    });
                    _controller.crop();
                  },
            child: Text(_cropping ? 'Cropping…' : 'Apply'),
          ),
        ],
      ),
      body: ColoredBox(
        color: Colors.black,
        child: Center(
          child: _error != null
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.white),
                    textAlign: TextAlign.center,
                  ),
                )
              : imageBytes == null
              ? const CircularProgressIndicator()
              : Crop(
                  image: imageBytes,
                  controller: _controller,
                  interactive: true,
                  baseColor: Colors.black,
                  maskColor: Colors.black54,
                  progressIndicator: const CircularProgressIndicator(),
                  initialRectBuilder: _cropArea == null
                      ? null
                      : InitialRectBuilder.withArea(_cropArea!),
                  onMoved: (_, imageArea) => _cropArea = imageArea,
                  onStatusChanged: (status) {
                    if (mounted) {
                      setState(() => _ready = status == CropStatus.ready);
                    }
                  },
                  onCropped: _applyCrop,
                ),
        ),
      ),
    );
  }
}
