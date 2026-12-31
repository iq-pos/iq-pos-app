import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/floor_table_model.dart';
import '../services/floor_table_service.dart';
import '../state/floor_plan_state.dart';
import '../utils/api_error_helper.dart';
import '../widgets/api_error_dialog.dart';
import '../widgets/app_dropdown.dart';

/// Full-screen visual Floor Plan Editor for POS Frontend.
///
/// Features:
/// - Long-press & movable drag-and-drop table repositioning across the 20px grid
/// - Single-tap (1 grid block) and long-press smooth continuous (2 grid blocks/sec) directional controls
/// - Selected-table header with Shape dropdown popup and touchscreen + / - size controls
/// - Auto-arrange tables in a clean 5-column grid & horizontal/vertical centering
/// - Multi-floor dropdown selector
/// - Full-width responsive layout with vertical-only scrolling
/// - Save Floor Plan with immediate persistence and local cache sync
class FloorPlanEditorScreen extends StatefulWidget {
  final int? initialFloorId;

  const FloorPlanEditorScreen({
    super.key,
    this.initialFloorId,
  });

  @override
  State<FloorPlanEditorScreen> createState() => _FloorPlanEditorScreenState();
}

enum _MoveDirection { left, right, top, bottom }

class _FloorPlanEditorScreenState extends State<FloorPlanEditorScreen> {
  bool _isLoading = true;
  bool _isSaving = false;

  List<FloorModel> _floors = [];
  int? _currentFloorId;
  FloorModel? _currentFloor;

  // Editable in-memory table instances for the current floor
  List<TableModel> _tables = [];
  int? _selectedTableId;
  int? _movableTableId;
  int? _draggingTableId;
  Offset _dragStartPointerGlobal = Offset.zero;
  double _dragStartTableX = 0;
  double _dragStartTableY = 0;
  double _dragCurrentTableX = 0;
  double _dragCurrentTableY = 0;

  // Toolbar settings
  bool _snapToGrid = true;
  final double _gridSize = 20.0;
  double _canvasWidth = 1200.0;
  double _canvasHeight = 800.0;

  // Directional smooth movement timer
  _MoveDirection? _activeMoveDirection;
  Timer? _moveTimer;
  double _continuousMoveX = 0;
  double _continuousMoveY = 0;

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  @override
  void dispose() {
    _moveTimer?.cancel();
    _moveTimer = null;
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoading = true);

    try {
      await FloorPlanState.instance.ensureLoaded();
      var loadedFloors = FloorPlanState.instance.floors;
      if (loadedFloors.isEmpty) {
        final res = await FloorTableService.instance.getFloors(forceApi: true);
        if (res['success'] == true && res['floors'] is List<FloorModel>) {
          loadedFloors = res['floors'] as List<FloorModel>;
        }
      }

      int? targetId = widget.initialFloorId;
      if (targetId == null && loadedFloors.isNotEmpty) {
        targetId = loadedFloors.first.id;
      } else if (targetId != null && !loadedFloors.any((f) => f.id == targetId) && loadedFloors.isNotEmpty) {
        targetId = loadedFloors.first.id;
      }

      _floors = loadedFloors;
      _currentFloorId = targetId;

      if (targetId != null) {
        _switchFloor(targetId, notifyState: false);
      }
    } catch (e) {
      debugPrint('FloorPlanEditorScreen._loadInitialData error: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _switchFloor(int floorId, {bool notifyState = true}) {
    _stopContinuousMove(snap: false);
    _currentFloorId = floorId;
    _selectedTableId = null;
    _movableTableId = null;
    _draggingTableId = null;

    final floorMatch = _floors.where((f) => f.id == floorId);
    _currentFloor = floorMatch.isNotEmpty ? floorMatch.first : null;
    _canvasWidth = (_currentFloor?.canvasWidth ?? 0) > 0 ? _currentFloor!.canvasWidth.toDouble() : 1200.0;
    _canvasHeight = (_currentFloor?.canvasHeight ?? 0) > 0 ? _currentFloor!.canvasHeight.toDouble() : 800.0;

    // Load tables for this floor from FloorPlanState
    final rawTables = FloorPlanState.instance.tablesForFloor(floorId);

    _tables = rawTables.map((t) {
      final rawShape = _normalizeShape(t.shape);
      final defaultW = rawShape == 'Rectangle' ? 140.0 : 100.0;
      final defaultH = rawShape == 'Rectangle' ? 90.0 : 100.0;
      final w = t.width > 0 ? t.width : defaultW;
      final h = t.height > 0 ? t.height : defaultH;
      return t.copyWith(
        shape: rawShape,
        width: w,
        height: h,
        positionX: t.positionX,
        positionY: t.positionY,
      );
    }).toList();

    // If all tables are unpositioned at (0, 0), auto-arrange them neatly (matching Admin Panel)
    final bool allAtZero = _tables.length > 1 &&
        _tables.every((t) => t.positionX == 0.0 && t.positionY == 0.0);
    if (allAtZero) {
      _applyAutoArrange();
    }

    if (notifyState && mounted) {
      setState(() {});
    }
  }

  static String _normalizeShape(String? shape) {
    switch ((shape ?? '').trim().toLowerCase()) {
      case 'rectangle':
        return 'Rectangle';
      case 'circle':
        return 'Circle';
      default:
        return 'Square';
    }
  }

  TableModel? get _selectedTable {
    if (_selectedTableId == null) return null;
    final match = _tables.where((t) => t.id == _selectedTableId);
    return match.isNotEmpty ? match.first : null;
  }

  void _selectFpTable(int? id) {
    if (_selectedTableId == id) return;
    _stopContinuousMove(snap: false);
    setState(() {
      _selectedTableId = id;
      if (id == null) {
        _movableTableId = null;
        _draggingTableId = null;
      } else if (_movableTableId != null && _movableTableId != id) {
        _movableTableId = null;
      }
    });
  }

  // ── Auto Arrange ───────────────────────────────────────────
  void _applyAutoArrange() {
    const int cols = 5;
    const double startX = 40.0;
    const double startY = 40.0;
    const double gapX = 30.0;
    const double gapY = 30.0;

    final updated = <TableModel>[];
    for (int i = 0; i < _tables.length; i++) {
      final t = _tables[i];
      final int col = i % cols;
      final int row = i ~/ cols;

      final double defaultW = t.shape == 'Rectangle' ? 140.0 : 100.0;
      final double defaultH = t.shape == 'Rectangle' ? 90.0 : 100.0;
      final double w = t.width > 0 ? t.width : defaultW;
      final double h = t.height > 0 ? t.height : defaultH;

      final double x = startX + col * (defaultW + gapX);
      final double y = startY + row * (defaultH + gapY);

      updated.add(t.copyWith(
        width: w,
        height: h,
        positionX: x,
        positionY: y,
      ));
    }

    _tables = updated;
  }

  // ── Table Alignment Actions ────────────────────────────────
  void _alignSelected(String type) {
    final t = _selectedTable;
    if (t == null) {
      _showToast('Select a table to align.', isError: true);
      return;
    }

    double newX = t.positionX;
    double newY = t.positionY;

    switch (type) {
      case 'left':
        newX = 20.0;
      case 'center':
        newX = (_canvasWidth - t.width) / 2;
      case 'right':
        newX = _canvasWidth - t.width - 20.0;
      case 'top':
        newY = 20.0;
      case 'middle':
        newY = (_canvasHeight - t.height) / 2;
      case 'bottom':
        newY = _canvasHeight - t.height - 20.0;
    }

    if (_snapToGrid) {
      newX = (newX / _gridSize).round() * _gridSize;
      newY = (newY / _gridSize).round() * _gridSize;
    }

    // Clamp inside canvas bounds
    newX = newX.clamp(0.0, _canvasWidth - t.width);
    newY = newY.clamp(0.0, _canvasHeight - t.height);

    _updateTable(t.copyWith(positionX: newX, positionY: newY));
  }

  void _updateTable(TableModel updated) {
    setState(() {
      final idx = _tables.indexWhere((t) => t.id == updated.id);
      if (idx != -1) {
        _tables[idx] = updated;
      }
    });
  }

  double _snapToValidGrid(double value, double maxBound) {
    if (maxBound <= 0) return 0.0;
    double snapped = (value / _gridSize).round() * _gridSize;
    if (snapped > maxBound) {
      snapped = (maxBound / _gridSize).floor() * _gridSize;
    }
    return snapped.clamp(0.0, maxBound);
  }

  // ── Directional Movement Controls (Left / Right / Top / Bottom) ──────────
  void _stepMoveSelected(_MoveDirection dir) {
    final t = _selectedTable;
    if (t == null) {
      _showToast('Select a table to move.', isError: true);
      return;
    }

    double dx = 0.0;
    double dy = 0.0;
    switch (dir) {
      case _MoveDirection.left:
        dx = -_gridSize;
      case _MoveDirection.right:
        dx = _gridSize;
      case _MoveDirection.top:
        dy = -_gridSize;
      case _MoveDirection.bottom:
        dy = _gridSize;
    }

    final double maxX = math.max(0.0, _canvasWidth - t.width);
    final double maxY = math.max(0.0, _canvasHeight - t.height);
    final double newX = (t.positionX + dx).clamp(0.0, maxX);
    final double newY = (t.positionY + dy).clamp(0.0, maxY);

    if (newX != t.positionX || newY != t.positionY) {
      _updateTable(t.copyWith(positionX: newX, positionY: newY));
    }
  }

  void _startContinuousMove(_MoveDirection dir) {
    _stopContinuousMove(snap: false);
    final t = _selectedTable;
    if (t == null) {
      _showToast('Select a table to move.', isError: true);
      return;
    }

    setState(() {
      _activeMoveDirection = dir;
      _continuousMoveX = t.positionX;
      _continuousMoveY = t.positionY;
    });

    // Smooth ~60fps motion advancing exactly 2 grid blocks (40px) per second.
    const Duration tickInterval = Duration(milliseconds: 16);
    final double stepPerTick = (_gridSize * 2.0) * (tickInterval.inMilliseconds / 1000.0);

    _moveTimer = Timer.periodic(tickInterval, (timer) {
      if (!mounted || _activeMoveDirection != dir) {
        timer.cancel();
        return;
      }
      final current = _selectedTable;
      if (current == null) {
        _stopContinuousMove(snap: false);
        return;
      }

      double dx = 0.0;
      double dy = 0.0;
      switch (dir) {
        case _MoveDirection.left:
          dx = -stepPerTick;
        case _MoveDirection.right:
          dx = stepPerTick;
        case _MoveDirection.top:
          dy = -stepPerTick;
        case _MoveDirection.bottom:
          dy = stepPerTick;
      }

      final double maxX = math.max(0.0, _canvasWidth - current.width);
      final double maxY = math.max(0.0, _canvasHeight - current.height);

      _continuousMoveX = (_continuousMoveX + dx).clamp(0.0, maxX);
      _continuousMoveY = (_continuousMoveY + dy).clamp(0.0, maxY);

      if (_continuousMoveX != current.positionX ||
          _continuousMoveY != current.positionY) {
        _updateTable(
          current.copyWith(
            positionX: _continuousMoveX,
            positionY: _continuousMoveY,
          ),
        );
      }
    });
  }

  void _stopContinuousMove({bool snap = true}) {
    _moveTimer?.cancel();
    _moveTimer = null;

    final bool wasMoving = _activeMoveDirection != null;
    if (!wasMoving) return;

    final current = _selectedTable;
    if (!mounted) {
      _activeMoveDirection = null;
      return;
    }

    setState(() {
      _activeMoveDirection = null;
      if (snap && current != null) {
        final double maxX = math.max(0.0, _canvasWidth - current.width);
        final double maxY = math.max(0.0, _canvasHeight - current.height);
        final double snappedX = _snapToValidGrid(current.positionX, maxX);
        final double snappedY = _snapToValidGrid(current.positionY, maxY);
        final idx = _tables.indexWhere((t) => t.id == current.id);
        if (idx != -1) {
          _tables[idx] = current.copyWith(
            positionX: snappedX,
            positionY: snappedY,
          );
        }
      }
    });
  }

  // ── Long-Press & Smooth Grid Table Dragging ──────────────────────────────
  void _startLongPressDrag(TableModel table, LongPressStartDetails details) {
    _stopContinuousMove(snap: false);
    setState(() {
      _selectedTableId = table.id;
      _movableTableId = table.id;
      _draggingTableId = table.id;
      _dragStartPointerGlobal = details.globalPosition;
      _dragStartTableX = table.positionX;
      _dragStartTableY = table.positionY;
      _dragCurrentTableX = table.positionX;
      _dragCurrentTableY = table.positionY;
    });
  }

  void _updateLongPressDrag(
    TableModel table,
    LongPressMoveUpdateDetails details, {
    required double scale,
  }) {
    if (_draggingTableId != table.id) return;

    final double safeScale = scale > 0.05 ? scale : 1.0;
    final double deltaX =
        (details.globalPosition.dx - _dragStartPointerGlobal.dx) / safeScale;
    final double deltaY =
        (details.globalPosition.dy - _dragStartPointerGlobal.dy) / safeScale;

    final double maxX = math.max(0.0, _canvasWidth - table.width);
    final double maxY = math.max(0.0, _canvasHeight - table.height);

    final double newX = (_dragStartTableX + deltaX).clamp(0.0, maxX);
    final double newY = (_dragStartTableY + deltaY).clamp(0.0, maxY);
    _dragCurrentTableX = newX;
    _dragCurrentTableY = newY;

    if (newX != table.positionX || newY != table.positionY) {
      _updateTable(table.copyWith(positionX: newX, positionY: newY));
    }
  }

  void _endLongPressDrag(TableModel table) {
    if (_draggingTableId != table.id) return;
    final current = _tables.firstWhere(
      (t) => t.id == table.id,
      orElse: () => table,
    );
    final double maxX = math.max(0.0, _canvasWidth - current.width);
    final double maxY = math.max(0.0, _canvasHeight - current.height);
    final double finalX = _snapToGrid
        ? _snapToValidGrid(current.positionX, maxX)
        : current.positionX.clamp(0.0, maxX);
    final double finalY = _snapToGrid
        ? _snapToValidGrid(current.positionY, maxY)
        : current.positionY.clamp(0.0, maxY);

    setState(() {
      _draggingTableId = null;
      final idx = _tables.indexWhere((t) => t.id == current.id);
      if (idx != -1) {
        _tables[idx] = current.copyWith(positionX: finalX, positionY: finalY);
      }
    });
  }

  void _handleMovablePanStart(TableModel table, DragStartDetails details) {
    if (_movableTableId != table.id) return;
    _stopContinuousMove(snap: false);
    setState(() {
      _selectedTableId = table.id;
      _draggingTableId = table.id;
      _dragStartPointerGlobal = details.globalPosition;
      _dragStartTableX = table.positionX;
      _dragStartTableY = table.positionY;
      _dragCurrentTableX = table.positionX;
      _dragCurrentTableY = table.positionY;
    });
  }

  void _handleMovablePanUpdate(
    TableModel table,
    DragUpdateDetails details, {
    required double scale,
  }) {
    if (_movableTableId != table.id || _draggingTableId != table.id) return;

    final double safeScale = scale > 0.05 ? scale : 1.0;
    _dragCurrentTableX += details.delta.dx / safeScale;
    _dragCurrentTableY += details.delta.dy / safeScale;

    final double maxX = math.max(0.0, _canvasWidth - table.width);
    final double maxY = math.max(0.0, _canvasHeight - table.height);

    final double newX = _dragCurrentTableX.clamp(0.0, maxX);
    final double newY = _dragCurrentTableY.clamp(0.0, maxY);

    if (newX != table.positionX || newY != table.positionY) {
      _updateTable(table.copyWith(positionX: newX, positionY: newY));
    }
  }

  void _handleMovablePanEnd(TableModel table) {
    _endLongPressDrag(table);
  }

  // ── Table Size Nudge ────────────────────────────────────────
  void _nudgeTableSize(TableModel table, double delta) {
    final bool isSquareOrCircle = table.shape.toLowerCase() != 'rectangle';
    const double minSize = 60.0;
    final double maxW = (_canvasWidth - table.positionX).clamp(minSize, 400.0);
    final double maxH = (_canvasHeight - table.positionY).clamp(minSize, 400.0);

    double newW = (table.width + delta).clamp(minSize, maxW);
    double newH = (table.height + delta).clamp(minSize, maxH);

    if (_snapToGrid) {
      newW = (newW / _gridSize).round() * _gridSize;
      newH = (newH / _gridSize).round() * _gridSize;
    }

    if (isSquareOrCircle) {
      final double unified = math.max(minSize, math.min(newW, newH));
      newW = unified;
      newH = unified;
    }

    newW = newW.clamp(minSize, maxW);
    newH = newH.clamp(minSize, maxH);

    if (newW != table.width || newH != table.height) {
      _updateTable(table.copyWith(
        width: newW,
        height: newH,
      ));
    }
  }

  // ── Shape Selection Handler ─────────────────────────────────
  void _handleInspectorShapeChange(String newShape) {
    final t = _selectedTable;
    if (t == null) return;

    double w = t.width;
    double h = t.height;

    if (newShape == 'Rectangle' && w == h) {
      w = 140.0;
      h = 90.0;
    } else if (newShape != 'Rectangle' && w != h) {
      final double size = math.max(w, h);
      w = size;
      h = size;
    }

    final double maxW = math.max(60.0, _canvasWidth - t.positionX);
    final double maxH = math.max(60.0, _canvasHeight - t.positionY);
    w = w.clamp(60.0, maxW);
    h = h.clamp(60.0, maxH);

    _updateTable(t.copyWith(shape: newShape, width: w, height: h));
  }

  // ── Save Floor Plan Layout ──────────────────────────────────
  Future<void> _saveFloorPlan() async {
    if (_currentFloorId == null) return;

    setState(() => _isSaving = true);

    try {
      final tablesPayload = _tables.map((t) => {
        'id': t.id,
        'shape': t.shape,
        'position_x': t.positionX,
        'position_y': t.positionY,
        'width': t.width,
        'height': t.height,
      }).toList();

      final res = await FloorTableService.instance.saveFloorPlanLayout(
        floorId: _currentFloorId!,
        canvasWidth: _canvasWidth,
        canvasHeight: _canvasHeight,
        tables: tablesPayload,
      );

      if (!mounted) return;

      if (res['success'] == true) {
        _showToast('Floor plan layout saved successfully.');
        // Pop back to Settings → Floor Plan Management Screen Section
        Navigator.of(context).pop(true);
      } else {
        setState(() => _isSaving = false);
        await showApiErrorPopupFromResult(context, res);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        await showApiErrorPopupFromResult(context, ApiErrorHelper.fromException(e));
      }
    }
  }

  void _showToast(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: GoogleFonts.inter(fontWeight: FontWeight.w600, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        backgroundColor: isError ? AppConstants.posRed : AppConstants.posGreenDark,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════
  //  BUILD UI
  // ════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: SafeArea(
        child: Column(
          children: [
            // ── Top Navigation / Action Bar ─────────────────────
            _buildTopAppBar(),

            // ── Top Editing Toolbar ─────────────────────────────
            _buildEditingToolbar(),

            // ── Canvas Viewport ─────────────────────────────────
            Expanded(
              child: _isLoading
                  ? const Center(
                      child: CircularProgressIndicator(
                        valueColor: AlwaysStoppedAnimation<Color>(AppConstants.posGreen),
                      ),
                    )
                  : _buildCanvasArea(),
            ),

            // ── Bottom Information Footer ───────────────────────
            _buildBottomFooter(),
          ],
        ),
      ),
    );
  }

  // ── Top Bar ─────────────────────────────────────────────────
  Widget _buildTopAppBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Back button
              InkWell(
                onTap: () => Navigator.of(context).pop(false),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.arrow_back_rounded, size: 16, color: Color(0xFF334155)),
                      const SizedBox(width: 6),
                      Text(
                        'Back to Settings',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF334155),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 14),

              // Title
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('📐', style: TextStyle(fontSize: 18)),
                  const SizedBox(width: 8),
                  Text(
                    'Floor Plan Editor',
                    style: GoogleFonts.inter(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Floor Selector Dropdown
              if (_floors.isNotEmpty) ...[
                Text(
                  'Floor:',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(width: 8),
                Container(
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      value: _currentFloorId,
                      icon: const Icon(Icons.arrow_drop_down_rounded, color: Color(0xFF64748B)),
                      items: _floors.map((f) {
                        return DropdownMenuItem<int>(
                          value: f.id,
                          child: Text(
                            f.name,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        );
                      }).toList(),
                      onChanged: (id) {
                        if (id != null && id != _currentFloorId) {
                          _switchFloor(id);
                        }
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 14),
              ],

              // Save Button
              ElevatedButton.icon(
                onPressed: _isSaving ? null : _saveFloorPlan,
                icon: _isSaving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      )
                    : const Icon(Icons.save_rounded, size: 16, color: Colors.white),
                label: Text(
                  _isSaving ? 'Saving…' : 'Save Floor Plan',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Top Toolbar ─────────────────────────────────────────────
  Widget _buildEditingToolbar() {
    final t = _selectedTable;
    final bool hasSelection = t != null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: const BoxDecoration(
        color: Color(0xFFF8FAFC),
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // ── Group 1: Layout ──
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Layout:',
                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: const Color(0xFF64748B)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(width: 8),
              _toolButton(
                label: 'Auto Arrange',
                icon: Icons.grid_view_rounded,
                tooltip: 'Auto-arrange all tables neatly in a grid',
                onTap: () {
                  setState(() => _applyAutoArrange());
                  _showToast('Tables auto-arranged in a neat grid.');
                },
              ),
              const SizedBox(width: 8),
              _toolButton(
                label: 'Grid Snap: ${_snapToGrid ? "ON" : "OFF"}',
                icon: _snapToGrid ? Icons.grid_on_rounded : Icons.grid_off_rounded,
                tooltip: 'Toggle snap to 20px grid',
                isActive: _snapToGrid,
                onTap: () {
                  setState(() => _snapToGrid = !_snapToGrid);
                },
              ),
            ],
          ),

          // ── Group 2: Directional Movement & Center Align ──
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Move:',
                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: const Color(0xFF64748B)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              _directionalMoveButton(
                key: const Key('move_left_btn'),
                label: 'Left',
                icon: Icons.arrow_back_rounded,
                tooltip: 'Tap: move 1 block left · Hold: smooth move left',
                direction: _MoveDirection.left,
              ),
              _directionalMoveButton(
                key: const Key('move_right_btn'),
                label: 'Right',
                icon: Icons.arrow_forward_rounded,
                tooltip: 'Tap: move 1 block right · Hold: smooth move right',
                direction: _MoveDirection.right,
              ),
              _directionalMoveButton(
                key: const Key('move_top_btn'),
                label: 'Top',
                icon: Icons.arrow_upward_rounded,
                tooltip: 'Tap: move 1 block up · Hold: smooth move up',
                direction: _MoveDirection.top,
              ),
              _directionalMoveButton(
                key: const Key('move_bottom_btn'),
                label: 'Bottom',
                icon: Icons.arrow_downward_rounded,
                tooltip: 'Tap: move 1 block down · Hold: smooth move down',
                direction: _MoveDirection.bottom,
              ),
              _toolButton(
                key: const Key('align_center_btn'),
                label: 'Center',
                icon: Icons.align_horizontal_center_rounded,
                tooltip: 'Align table horizontally center',
                onTap: () => hasSelection ? _alignSelected('center') : _showToast('Select a table to align.', isError: true),
              ),
              _toolButton(
                key: const Key('align_middle_btn'),
                label: 'Middle',
                icon: Icons.align_vertical_center_rounded,
                tooltip: 'Align table vertically middle',
                onTap: () => hasSelection ? _alignSelected('middle') : _showToast('Select a table to align.', isError: true),
              ),
            ],
          ),

          // ── Group 3: Selected Table Header (Shape Popup & Large Touch + / - Size Controls) ──
          if (t != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppConstants.posGreenBorder),
              ),
              child: Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Table: ',
                        style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: const Color(0xFF64748B)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        t.tableName,
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Shape:',
                        style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(width: 6),
                      AppDropdown<String>(
                        key: const Key('table_shape_dropdown'),
                        value: t.shape,
                        hint: 'Shape',
                        width: 132,
                        height: 36,
                        items: const [
                          AppDropdownItem(value: 'Square', label: 'Square'),
                          AppDropdownItem(value: 'Rectangle', label: 'Rectangle'),
                          AppDropdownItem(value: 'Circle', label: 'Circle'),
                        ],
                        onChanged: _handleInspectorShapeChange,
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Size:',
                        style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(width: 6),
                      _headerResizeButton(
                        key: Key('table_resize_minus_${t.id}'),
                        icon: Icons.remove_rounded,
                        tooltip: 'Decrease size (-20px)',
                        isPlus: false,
                        onTap: () => _nudgeTableSize(t, -20),
                      ),
                      const SizedBox(width: 8),
                      _headerResizeButton(
                        key: Key('table_resize_plus_${t.id}'),
                        icon: Icons.add_rounded,
                        tooltip: 'Increase size (+20px)',
                        isPlus: true,
                        onTap: () => _nudgeTableSize(t, 20),
                      ),
                    ],
                  ),
                ],
              ),
            )
          else
            Text(
              'Table: —',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF94A3B8),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
        ],
      ),
    );
  }

  Widget _directionalMoveButton({
    required Key key,
    required String label,
    required IconData icon,
    required String tooltip,
    required _MoveDirection direction,
  }) {
    final bool isHolding = _activeMoveDirection == direction;
    return Tooltip(
      message: tooltip,
      child: Listener(
        onPointerUp: (_) => _stopContinuousMove(),
        onPointerCancel: (_) => _stopContinuousMove(),
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: () => _stepMoveSelected(direction),
          onLongPressStart: (_) => _startContinuousMove(direction),
          onLongPressEnd: (_) => _stopContinuousMove(),
          onLongPressCancel: () => _stopContinuousMove(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: isHolding ? const Color(0xFFDCFCE7) : Colors.white,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: isHolding ? AppConstants.posGreen : const Color(0xFFCBD5E1),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 15,
                  color: isHolding ? AppConstants.posGreenDark : const Color(0xFF334155),
                ),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isHolding ? AppConstants.posGreenDark : const Color(0xFF334155),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _headerResizeButton({
    required Key key,
    required IconData icon,
    required String tooltip,
    required bool isPlus,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 44,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isPlus ? const Color(0xFFDCFCE7) : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isPlus ? AppConstants.posGreen : const Color(0xFF94A3B8),
                width: 1.5,
              ),
            ),
            child: Icon(
              icon,
              size: 22,
              color: isPlus ? AppConstants.posGreenDark : const Color(0xFF1E293B),
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolButton({
    Key? key,
    required String label,
    IconData? icon,
    required String tooltip,
    required VoidCallback onTap,
    bool enabled = true,
    bool isActive = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        key: key,
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: isActive ? const Color(0xFFDCFCE7) : Colors.white,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: isActive ? AppConstants.posGreen : const Color(0xFFCBD5E1),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 14,
                    color: !enabled
                        ? const Color(0xFF94A3B8)
                        : (isActive ? AppConstants.posGreenDark : const Color(0xFF334155)),
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: !enabled
                        ? const Color(0xFF94A3B8)
                        : (isActive ? AppConstants.posGreenDark : const Color(0xFF334155)),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Canvas Area (Responsive full-width, vertical scroll only) ─
  Widget _buildCanvasArea() {
    return Container(
      color: const Color(0xFFE2E8F0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final double viewportWidth = constraints.maxWidth.isFinite && constraints.maxWidth > 0
              ? constraints.maxWidth
              : _canvasWidth;
          final double viewportHeight = constraints.maxHeight.isFinite && constraints.maxHeight > 0
              ? constraints.maxHeight
              : _canvasHeight;

          final double logicalWidth = _tables.fold<double>(
            _canvasWidth,
            (prev, t) => math.max(prev, t.positionX + t.width + 20.0),
          );
          final double scale = logicalWidth > 0 ? (viewportWidth / logicalWidth) : 1.0;

          final double logicalHeight = _tables.fold<double>(
            _canvasHeight,
            (prev, t) => math.max(prev, t.positionY + t.height + 40.0),
          );
          final double renderHeight = math.max(viewportHeight, logicalHeight * scale);

          return Scrollbar(
            thumbVisibility: true,
            child: SingleChildScrollView(
              key: const Key('floor_plan_editor_vertical_scroll'),
              scrollDirection: Axis.vertical,
              physics: (_draggingTableId != null || _activeMoveDirection != null)
                  ? const NeverScrollableScrollPhysics()
                  : null,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _selectFpTable(null),
                child: Container(
                  width: viewportWidth,
                  height: renderHeight,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: const Color(0xFF94A3B8), width: 1),
                  ),
                  child: Stack(
                    children: [
                      // Proportional grid background matching canvas scale
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _FloorPlanEditorGridPainter(
                            gridSize: math.max(4.0, _gridSize * scale),
                          ),
                        ),
                      ),

                      // Empty state guidance
                      if (_tables.isEmpty)
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.table_restaurant_outlined, size: 48, color: Color(0xFF94A3B8)),
                              const SizedBox(height: 12),
                              Text(
                                'No tables found on ${_currentFloor?.name ?? "this floor"}',
                                style: GoogleFonts.inter(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF475569),
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Create tables in Settings → Floor & Table Management.',
                                style: GoogleFonts.inter(fontSize: 12.5, color: const Color(0xFF64748B)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                        ),

                      // Table items rendered proportionally inside fixed canvas width
                      for (final table in _tables)
                        _buildCanvasTableItem(table, scale: scale),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildCanvasTableItem(TableModel table, {double scale = 1.0}) {
    final bool isSelected = _selectedTableId == table.id;
    final bool isMovable = _movableTableId == table.id;
    final bool isDragging = _draggingTableId == table.id;
    final bool isMovingContinuously =
        isSelected && _activeMoveDirection != null;
    final bool isCircle = table.shape.toLowerCase() == 'circle';

    // Status pill text and colors
    final bool isOccupied = table.hasActiveOrder;
    final bool isReserved = table.status == 'Reserved' && !isOccupied;
    final String statusLabel = isOccupied ? 'Occupied' : (isReserved ? 'Reserved' : 'Available');

    final Color statusBg = isOccupied
        ? const Color(0xFFFFEDD5)
        : (isReserved ? const Color(0xFFF1F5F9) : const Color(0xFFDCFCE7));

    final Color statusColor = isOccupied
        ? const Color(0xFFC2410C)
        : (isReserved ? const Color(0xFF475569) : const Color(0xFF15803D));

    final double cardWidth = table.width * scale;
    final double cardHeight = table.height * scale;

    return AnimatedPositioned(
      duration: (isDragging || isMovingContinuously)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeInOutCubic,
      left: table.positionX * scale,
      top: table.positionY * scale,
      width: cardWidth,
      height: cardHeight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _selectFpTable(table.id),
        onLongPressStart: (details) => _startLongPressDrag(table, details),
        onLongPressMoveUpdate: (details) =>
            _updateLongPressDrag(table, details, scale: scale),
        onLongPressEnd: (_) => _endLongPressDrag(table),
        onLongPressCancel: () => _endLongPressDrag(table),
        onPanStart:
            isMovable ? (details) => _handleMovablePanStart(table, details) : null,
        onPanUpdate: isMovable
            ? (details) => _handleMovablePanUpdate(table, details, scale: scale)
            : null,
        onPanEnd: isMovable ? (_) => _handleMovablePanEnd(table) : null,
        child: AnimatedContainer(
          key: ValueKey('table_card_body_${table.id}_${table.shape}'),
          duration: isDragging ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeInOutCubic,
          width: cardWidth,
          height: cardHeight,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white,
            shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
            borderRadius: isCircle ? null : BorderRadius.circular(12),
            border: Border.all(
              color: isMovable
                  ? const Color(0xFFF59E0B)
                  : (isSelected ? AppConstants.posGreen : const Color(0xFFE2E8F0)),
              width: (isMovable || isSelected) ? 2.5 : 1.5,
            ),
            boxShadow: [
              if (isDragging)
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 16,
                  spreadRadius: 2,
                  offset: const Offset(0, 6),
                )
              else if (isMovable)
                BoxShadow(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
                  blurRadius: 12,
                  spreadRadius: 2,
                )
              else if (isSelected)
                BoxShadow(
                  color: AppConstants.posGreen.withValues(alpha: 0.3),
                  blurRadius: 10,
                  spreadRadius: 2,
                )
              else
                const BoxShadow(
                  color: Color(0x0A000000),
                  blurRadius: 6,
                  offset: Offset(0, 2),
                ),
            ],
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (isMovable) ...[
                        const Icon(Icons.pan_tool_rounded, size: 12, color: Color(0xFFF59E0B)),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        table.tableName,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF1E293B),
                          height: 1.15,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: isMovable ? const Color(0xFFFEF3C7) : statusBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      isMovable ? '✋ Movable' : statusLabel,
                      style: GoogleFonts.inter(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: isMovable ? const Color(0xFFB45309) : statusColor,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Bottom Information Footer ───────────────────────────────
  Widget _buildBottomFooter() {
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: const BoxDecoration(
        color: Color(0xFFF8FAFC),
        border: Border(top: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
      ),
      child: Row(
        children: [
          const Icon(Icons.lightbulb_outline_rounded, size: 15, color: Color(0xFF64748B)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Tap to select · Long-press table to drag smoothly · Use Left/Right/Top/Bottom & + / - in header',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w500, color: const Color(0xFF64748B)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFFE2E8F0),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '${_tables.length} table${_tables.length == 1 ? "" : "s"}',
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF334155),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }
}

/// Lightweight grid background painter rendering a clean 20px grid
/// exactly matching the Admin Panel Floor Plan Editor canvas.
class _FloorPlanEditorGridPainter extends CustomPainter {
  final double gridSize;

  const _FloorPlanEditorGridPainter({this.gridSize = 20.0});

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = const Color(0xFFF1F5F9)
      ..strokeWidth = 1.0;

    for (double x = 0; x <= size.width; x += gridSize) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), linePaint);
    }

    for (double y = 0; y <= size.height; y += gridSize) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _FloorPlanEditorGridPainter oldDelegate) =>
      oldDelegate.gridSize != gridSize;
}
