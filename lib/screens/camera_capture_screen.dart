import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

class CameraCaptureScreen extends StatefulWidget {
  const CameraCaptureScreen({super.key});

  @override
  State<CameraCaptureScreen> createState() => _CameraCaptureScreenState();
}

class _CameraCaptureScreenState extends State<CameraCaptureScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  final List<Uint8List> _pages = [];
  bool _loading = true;
  bool _takingPicture = false;
  bool _permissionDenied = false;
  bool _permanentlyDenied = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      final controller = _controller;
      _controller = null;
      controller?.dispose();
    } else if (state == AppLifecycleState.resumed &&
        _controller == null &&
        !_loading &&
        !_permissionDenied) {
      _initializeCamera();
    }
  }

  Future<void> _initializeCamera() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      var permission = await Permission.camera.status;
      if (!permission.isGranted && !permission.isPermanentlyDenied) {
        permission = await Permission.camera.request();
      }
      if (!permission.isGranted) {
        if (mounted) {
          setState(() {
            _permissionDenied = true;
            _permanentlyDenied = permission.isPermanentlyDenied;
            _loading = false;
            _error = 'Camera access is needed to capture document pages.';
          });
        }
        return;
      }
      _permissionDenied = false;
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw StateError('No camera is available.');
      final camera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        camera,
        ResolutionPreset.high,
        enableAudio: false,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      final previous = _controller;
      _controller = controller;
      await previous?.dispose();
      setState(() {
        _loading = false;
        _error = null;
      });
    } on CameraException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _permissionDenied = error.code == 'CameraAccessDenied';
        _error = _permissionDenied
            ? 'Camera permission was denied. Allow camera access and retry.'
            : 'Could not open the camera (${error.code}). ${error.description ?? ''}';
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not open the camera: $error';
        });
      }
    }
  }

  Future<void> _capturePage() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        _takingPicture) {
      return;
    }
    setState(() => _takingPicture = true);
    try {
      final file = await controller.takePicture();
      final bytes = await file.readAsBytes();
      try {
        await File(file.path).delete();
      } on FileSystemException {
        // Temporary camera files are outside the document store; cleanup is best effort.
      }
      if (mounted) setState(() => _pages.add(bytes));
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not capture page: $error');
      }
    } finally {
      if (mounted) setState(() => _takingPicture = false);
    }
  }

  void _removePage(int index) => setState(() => _pages.removeAt(index));

  void _finish() =>
      Navigator.of(context)
          .pop<List<Uint8List>>(List<Uint8List>.unmodifiable(_pages));

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(
        title: Text('Capture pages (${_pages.length})'),
        actions: [
          TextButton(
            onPressed: _pages.isEmpty || _takingPicture ? null : _finish,
            child: const Text('Done'),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _permissionDenied
          ? _permissionMessage()
          : controller == null || !controller.value.isInitialized
          ? _errorMessage()
          : Column(
              children: [
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: controller.value.aspectRatio,
                      child: CameraPreview(controller),
                    ),
                  ),
                ),
                if (_pages.isNotEmpty)
                  SizedBox(
                    height: 92,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      itemCount: _pages.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, index) => Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.memory(
                              _pages[index],
                              width: 58,
                              height: 76,
                              fit: BoxFit.cover,
                            ),
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            child: IconButton.filledTonal(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Remove page ${index + 1}',
                              onPressed: () => _removePage(index),
                              icon: const Icon(Icons.close, size: 16),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                  child: Row(
                    children: [
                      Expanded(child: Text('${_pages.length} pages captured')),
                      FloatingActionButton(
                        heroTag: 'capturePageButton',
                        onPressed: _takingPicture ? null : _capturePage,
                        tooltip: 'Capture page',
                        child: _takingPicture
                            ? const SizedBox.square(
                                dimension: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.camera_alt_outlined),
                      ),
                      const SizedBox(width: 16),
                      IconButton(
                        tooltip: 'Finish document',
                        onPressed: _pages.isEmpty || _takingPicture
                            ? null
                            : _finish,
                        icon: const Icon(Icons.check_circle_outline, size: 32),
                      ),
                    ],
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _permissionMessage() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.no_photography_outlined, size: 56),
          const SizedBox(height: 12),
          Text(_error ?? 'Camera access is required to capture pages.'),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _permanentlyDenied ? openAppSettings : _initializeCamera,
            icon: Icon(
              _permanentlyDenied ? Icons.settings_outlined : Icons.refresh,
            ),
            label: Text(
              _permanentlyDenied ? 'Open app settings' : 'Request permission',
            ),
          ),
        ],
      ),
    ),
  );

  Widget _errorMessage() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.camera_alt_outlined, size: 56),
          const SizedBox(height: 12),
          Text(_error ?? 'Camera is unavailable.'),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _initializeCamera,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry camera'),
          ),
        ],
      ),
    ),
  );
}
