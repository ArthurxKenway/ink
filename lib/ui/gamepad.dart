import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:gamepads/gamepads.dart';

import 'primitives.dart';

/// What the shell does for the buttons that aren't plain focus movement.
class PadHandlers {
  VoidCallback? back;
  void Function(int delta)? tab;
  VoidCallback? search;
  VoidCallback? start;
}

/// Turns a game controller into focus movement and button presses.
///
/// D-pad / left stick move focus (held, they repeat), A activates, B goes back,
/// X opens the options menu, Y searches, LB/RB switch tabs, Start opens settings.
class Pad extends ChangeNotifier {
  Pad._();
  static final Pad instance = Pad._();

  final handlers = PadHandlers();
  StreamSubscription<NormalizedGamepadEvent>? _sub;
  StreamSubscription<GamepadConnectionEvent>? _conn;

  /// A controller has been seen since Ink started.
  bool connected = false;

  /// The last input came from the controller (button hints show then).
  bool active = false;

  TraversalDirection? _held;
  Timer? _repeat;
  final Map<GamepadAxis, double> _axes = {};

  void start() {
    if (_sub != null) return;
    try {
      _sub = Gamepads.normalizedEvents.listen(_onEvent, onError: (e) => debugPrint('Pad: $e'));
      _conn = Gamepads.connectionEvents.listen((e) {
        connected = e.type == GamepadConnectionEventType.connected || connected;
        notifyListeners();
      }, onError: (_) {});
      Gamepads.list().then((l) {
        if (l.isNotEmpty) {
          connected = true;
          notifyListeners();
        }
      }).catchError((_) {});
    } catch (e) {
      debugPrint('Pad: no controller support here ($e)');
    }
    // Using the mouse or touch hides the focus ring again.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  void _onPointer(PointerEvent e) {
    if (e is PointerDownEvent && active) {
      active = false;
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
      notifyListeners();
    }
  }

  void _wake() {
    connected = true;
    if (!active) {
      active = true;
      notifyListeners();
    }
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  }

  void _onEvent(NormalizedGamepadEvent e) {
    if (e.axis != null) return _onAxis(e.axis!, e.value);
    final down = e.value > .5;
    switch (e.button) {
      case GamepadButton.dpadUp:
        _hold(TraversalDirection.up, down);
      case GamepadButton.dpadDown:
        _hold(TraversalDirection.down, down);
      case GamepadButton.dpadLeft:
        _hold(TraversalDirection.left, down);
      case GamepadButton.dpadRight:
        _hold(TraversalDirection.right, down);
      default:
        if (!down) return;
        _wake();
        switch (e.button) {
          case GamepadButton.a:
            _invoke(const ActivateIntent());
          case GamepadButton.b:
            handlers.back?.call();
          case GamepadButton.x:
            _invoke(const MenuIntent());
          case GamepadButton.y:
            handlers.search?.call();
          case GamepadButton.leftBumper || GamepadButton.leftTrigger:
            handlers.tab?.call(-1);
          case GamepadButton.rightBumper || GamepadButton.rightTrigger:
            handlers.tab?.call(1);
          case GamepadButton.start || GamepadButton.home:
            handlers.start?.call();
          case GamepadButton.back:
            handlers.back?.call();
          default:
        }
    }
  }

  /// The left stick acts like the D-pad once pushed past halfway.
  void _onAxis(GamepadAxis a, double v) {
    if (a != GamepadAxis.leftStickX && a != GamepadAxis.leftStickY) return;
    _axes[a] = v;
    final x = _axes[GamepadAxis.leftStickX] ?? 0, y = _axes[GamepadAxis.leftStickY] ?? 0;
    TraversalDirection? d;
    if (x.abs() > .6 || y.abs() > .6) {
      d = x.abs() > y.abs()
          ? (x > 0 ? TraversalDirection.right : TraversalDirection.left)
          : (y > 0 ? TraversalDirection.up : TraversalDirection.down);
    }
    if (d == _held) return;
    if (_held != null) _hold(_held!, false);
    if (d != null) _hold(d, true);
  }

  void _hold(TraversalDirection d, bool down) {
    if (!down) {
      if (_held == d) {
        _held = null;
        _repeat?.cancel();
      }
      return;
    }
    _wake();
    _held = d;
    _move(d);
    _repeat?.cancel();
    _repeat = Timer(const Duration(milliseconds: 380), () {
      _repeat = Timer.periodic(const Duration(milliseconds: 110), (_) {
        if (_held == d) _move(d);
      });
    });
  }

  void _move(TraversalDirection d) {
    NavInput.mark();
    final f = FocusManager.instance.primaryFocus;
    if (f == null || f.context == null || f == FocusManager.instance.rootScope) return;
    // Text fields keep left/right for the caret; leave them with up/down.
    f.focusInDirection(d);
  }

  void _invoke(Intent intent) {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return;
    Actions.maybeInvoke(ctx, intent);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _conn?.cancel();
    _repeat?.cancel();
    super.dispose();
  }
}
