part of 'console.dart';

class _OnBackPressedDispatcher with WidgetsBindingObserver {
  Future<bool> Function()? _willPop;
  final List<Future<bool> Function()> _willPops = [];

  static const double _kBackGestureWidth = 20.0;
  static const double _kMinFlingVelocity = 1.0;

  bool _isPredictiveBackInProgress = false;
  bool _isPointerRouteAdded = false;
  HorizontalDragGestureRecognizer? _iosBackRecognizer;
  double _iosDragOffset = 0.0;
  int _iosActiveViewId = 0;
  int? _iosPendingViewId;
  int? _iosHandledPointer;

  bool get _hasInterceptors => _willPops.isNotEmpty || _willPop != null;

  bool get _isCupertinoPlatform =>
      (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.macOS)) ||
      (kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  void addWillPopCallback(Future<bool> Function() callback) {
    final wasActive = _hasInterceptors;
    _willPops.add(callback);
    if (!wasActive && _hasInterceptors) {
      _syncBackInterceptionState();
    }
  }

  void removerWillPopCallback(Future<bool> Function() callback) {
    _willPops.remove(callback);
    if (!_hasInterceptors) {
      _isPredictiveBackInProgress = false;
      _syncBackInterceptionState();
    }
  }

  _OnBackPressedDispatcher();

  void _syncBackInterceptionState() {
    _syncFrameworkHandlesBack();
    _syncIosBackGestureListener();
  }

  void _syncFrameworkHandlesBack() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    final navigator = AnConsole.instance._navigator;
    if (_hasInterceptors) {
      if (navigator != null && navigator.mounted) {
        final overlayContext = navigator.overlay?.context;
        if (overlayContext != null && overlayContext.mounted) {
          const NavigationNotification(canHandlePop: true)
              .dispatch(overlayContext);
          return;
        }
      }
      SystemNavigator.setFrameworkHandlesBack(true);
    } else {
      if (navigator != null && navigator.mounted) {
        final overlayContext = navigator.overlay?.context;
        if (overlayContext != null && overlayContext.mounted) {
          final hasBlockingRoute = _hasCurrentRouteBlockingPop(overlayContext);
          NavigationNotification(canHandlePop: hasBlockingRoute)
              .dispatch(overlayContext);
          return;
        }
      }
      SystemNavigator.setFrameworkHandlesBack(false);
    }
  }

  bool _hasCurrentRouteBlockingPop(BuildContext overlayContext) {
    bool blocking = false;
    void visit(Element element) {
      if (blocking) return;
      final widget = element.widget;
      if (widget is _ConsoleWidget || widget is _ConsoleFloatingButton) {
        return;
      }
      if (widget is PopScope && !widget.canPop) {
        blocking = true;
        return;
      }
      element.visitChildren(visit);
    }

    (overlayContext as Element).visitChildren(visit);
    return blocking;
  }

  void _syncIosBackGestureListener() {
    if (_hasInterceptors && _isCupertinoPlatform) {
      if (!_isPointerRouteAdded) {
        GestureBinding.instance.pointerRouter
            .addGlobalRoute(_handlePointerEvent);
        _isPointerRouteAdded = true;
      }
    } else {
      if (_isPointerRouteAdded) {
        GestureBinding.instance.pointerRouter
            .removeGlobalRoute(_handlePointerEvent);
        _isPointerRouteAdded = false;
      }
      _iosBackRecognizer?.dispose();
      _iosBackRecognizer = null;
      _iosDragOffset = 0.0;
      _iosPendingViewId = null;
      _iosHandledPointer = null;
    }
  }

  bool _shouldHandleIosPointer(PointerDownEvent event) {
    if (!_hasInterceptors || !_isCupertinoPlatform) {
      return false;
    }
    if (kIsWeb && event.kind == PointerDeviceKind.mouse) {
      return false;
    }
    return _isInStartEdgeArea(event.position, event.viewId);
  }

  void _handleEdgePointerDown(PointerDownEvent event) {
    if (!_shouldHandleIosPointer(event)) {
      return;
    }
    _iosHandledPointer = event.pointer;
    _iosPendingViewId = event.viewId;
    _ensureIosBackRecognizer().addPointer(event);
  }

  void _handlePointerEvent(PointerEvent event) {
    if (event is! PointerDownEvent) {
      return;
    }
    if (_iosHandledPointer == event.pointer) {
      _iosHandledPointer = null;
      return;
    }
    if (!_shouldHandleIosPointer(event)) {
      return;
    }
    _iosPendingViewId = event.viewId;
    _ensureIosBackRecognizer().addPointer(event);
  }

  HorizontalDragGestureRecognizer _ensureIosBackRecognizer() {
    return _iosBackRecognizer ??=
        HorizontalDragGestureRecognizer(debugOwner: this)
          ..onStart = _handleIosDragStart
          ..onUpdate = _handleIosDragUpdate
          ..onEnd = _handleIosDragEnd
          ..onCancel = _handleIosDragCancel;
  }

  TextDirection _getTextDirection() {
    final context = AnConsole.instance._navigator?.overlay?.context ??
        AnConsole.instance._navigator?.context;
    if (context != null && context.mounted) {
      final directionality = context
          .getElementForInheritedWidgetOfExactType<Directionality>()
          ?.widget;
      if (directionality is Directionality) {
        return directionality.textDirection;
      }
    }
    return TextDirection.ltr;
  }

  ({double width, double leftPadding, double rightPadding}) _getViewMetrics(
      int viewId) {
    final context = AnConsole.instance._navigator?.overlay?.context ??
        AnConsole.instance._navigator?.context;
    if (context != null && context.mounted) {
      final mediaQuery =
          context.getElementForInheritedWidgetOfExactType<MediaQuery>()?.widget;
      if (mediaQuery is MediaQuery) {
        return (
          width: mediaQuery.data.size.width,
          leftPadding: mediaQuery.data.padding.left,
          rightPadding: mediaQuery.data.padding.right,
        );
      }
    }
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    final view = dispatcher.view(id: viewId) ?? dispatcher.implicitView;
    if (view == null) {
      return (width: 0.0, leftPadding: 0.0, rightPadding: 0.0);
    }
    final dpr = view.devicePixelRatio > 0 ? view.devicePixelRatio : 1.0;
    return (
      width: view.physicalSize.width / dpr,
      leftPadding: view.padding.left / dpr,
      rightPadding: view.padding.right / dpr,
    );
  }

  bool _isInStartEdgeArea(Offset position, int viewId) {
    final metrics = _getViewMetrics(viewId);
    if (metrics.width <= 0) return false;
    final textDirection = _getTextDirection();
    switch (textDirection) {
      case TextDirection.ltr:
        final edgeWidth = max(metrics.leftPadding, _kBackGestureWidth);
        return position.dx >= 0 && position.dx <= edgeWidth;
      case TextDirection.rtl:
        final edgeWidth = max(metrics.rightPadding, _kBackGestureWidth);
        return position.dx <= metrics.width &&
            position.dx >= metrics.width - edgeWidth;
    }
  }

  double _convertToLogical(double value) {
    return switch (_getTextDirection()) {
      TextDirection.rtl => -value,
      TextDirection.ltr => value,
    };
  }

  void _handleIosDragStart(DragStartDetails details) {
    _iosDragOffset = 0.0;
    _iosActiveViewId = _iosPendingViewId ?? 0;
  }

  void _handleIosDragUpdate(DragUpdateDetails details) {
    _iosDragOffset += _convertToLogical(details.primaryDelta ?? 0.0);
  }

  void _handleIosDragEnd(DragEndDetails details) {
    final metrics = _getViewMetrics(_iosActiveViewId);
    final width = metrics.width;
    final dragOffset = _iosDragOffset;
    _iosDragOffset = 0.0;
    _iosPendingViewId = null;
    _iosHandledPointer = null;

    if (width <= 0 || !_hasInterceptors) {
      return;
    }

    final logicalVelocity =
        _convertToLogical(details.velocity.pixelsPerSecond.dx) / width;

    final bool shouldPop;
    if (logicalVelocity.abs() >= _kMinFlingVelocity) {
      shouldPop = logicalVelocity > 0;
    } else {
      shouldPop = (dragOffset / width) >= 0.5;
    }

    if (shouldPop) {
      didPopRoute();
    }
  }

  void _handleIosDragCancel() {
    _iosDragOffset = 0.0;
    _iosPendingViewId = null;
    _iosHandledPointer = null;
  }

  @override
  Future<bool> didPopRoute() async {
    if (_willPops.isNotEmpty) {
      for (var fun in [..._willPops.reversed]) {
        if (await fun.call() == true) {
          return true;
        }
      }
    }

    if (_willPop == null) return false;
    return !(await _willPop!());
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (!_hasInterceptors) {
      return false;
    }
    _isPredictiveBackInProgress = true;
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    // Keep consuming predictive back updates while active.
  }

  @override
  void handleCommitBackGesture() {
    if (!_isPredictiveBackInProgress) {
      return;
    }
    _isPredictiveBackInProgress = false;
    if (_hasInterceptors) {
      didPopRoute();
    }
  }

  @override
  void handleCancelBackGesture() {
    _isPredictiveBackInProgress = false;
  }
}

_OnBackPressedDispatcher? _hookedOnBackPressedDispatcher;

void _hookOnBackPressed() {
  if (_hookedOnBackPressedDispatcher != null) return;
  try {
    final dispatcher = _OnBackPressedDispatcher();
    WidgetsBinding.instance.addObserver(dispatcher);
    _hookedOnBackPressedDispatcher = dispatcher;
    _willShow();
  } catch (_) {}
}

ValueNotifier<bool> _toolsStatus = ValueNotifier(AnConsole.instance._isEnable);

OverlayEntry? _btnConsole;

OverlayEntry _createFloatingButton() {
  return OverlayEntry(
      builder: (BuildContext c) =>
          _ConsoleFloatingButton(toolsStatus: _toolsStatus));
}

bool _willShowing = false;

void _willShow() {
  if (_willShowing) return;
  try {
    WidgetsBinding.instance.addPostFrameCallback(_willShowWait);
    _willShowing = true;
  } catch (_) {}
}

void _willShowWait(Duration _) {
  if (!_toolsStatus.value) {
    _willShowing = false;
  }
  if (!_willShowing) return;
  if (_btnConsole != null &&
      AnConsole.instance._navigator != null &&
      !AnConsole.instance._navigator!.mounted) {
    _btnConsole = null;
    AnConsole.instance._navigator = null;
  }
  if (_btnConsole == null) {
    var navigator = AnConsole.instance._navigator;
    if (navigator != null && !navigator.mounted) {
      navigator = null;
    }
    navigator ??= WidgetsBinding.instance.rootElement
        ?.findStateForChildren<NavigatorState>();
    if (navigator == null) {
      WidgetsBinding.instance.addPostFrameCallback(_willShowWait);
    } else {
      _willShowing = false;
      _btnConsole = _createFloatingButton();
      AnConsole.instance._navigator = navigator;
      navigator.overlay?.insert(_btnConsole!);
    }
  } else {
    _willShowing = false;
  }
}

void _show() {
  if (_toolsStatus.value) {
    if (_btnConsole == null ||
        (AnConsole.instance._navigator != null &&
            !AnConsole.instance._navigator!.mounted)) {
      _willShow();
    }
    return;
  }
  _toolsStatus.value = true;
  if (_btnConsole == null ||
      (AnConsole.instance._navigator != null &&
          !AnConsole.instance._navigator!.mounted)) {
    _willShow();
  }
}

void _hide() {
  _toolsStatus.value = false;
}

extension on Element {
  T? findStateForChildren<T extends State>() => _findStateForChildren(this);

  T? _findStateForChildren<T extends State>(Element element) {
    if (element is StatefulElement && element.state is T) {
      return element.state as T;
    }
    T? target;
    element.visitChildElements((e) => target ??= _findStateForChildren(e));
    return target;
  }
}

//
// class ConsoleNavigatorObserver extends NavigatorTopRouteChangeObserver {
//   //某些路由下不展示的过滤器
//   final List<RoutePredicate> _fitter = [];
//
//   final ValueNotifier<bool> _toolsStatus = ValueNotifier(false);
//
//   final List<_ConsoleRoute> _routes = [];
//
//   //
//   // final _OnBackPressedDispatcher _onBackPressedDispatcher =
//   //     _OnBackPressedDispatcher();
//
//   ConsoleNavigatorObserver._() {
//     // WidgetsBinding.instance.addObserver(_onBackPressedDispatcher);
//   }
//
//   static final ConsoleNavigatorObserver _instance =
//       ConsoleNavigatorObserver._();
//
//   void _addConsole(_ConsoleRoute route) {
//     _routes.add(route);
//   }
//
//   @override
//   void onTopRouteChange(Route? route) {
//     if (!AnConsole.instance.isEnable) return;
//     if (route is ModalBottomSheetRoute || route is DialogRoute) {
//       _toolsStatus.value = false;
//     } else if (route?.settings != null && _fitter.any((e) => e.call(route!))) {
//       _toolsStatus.value = false;
//     } else if (route?.settings != null) {
//       _toolsStatus.value = true;
//       if (_btnConsole == null && _routes.isNotEmpty) {
//         _btnConsole = _createFloatingButton();
//         WidgetsBinding.instance.addPostFrameCallback((_) {
//           if (_btnConsole != null) {
//             navigator?.overlay?.insert(_btnConsole!);
//           }
//         });
//       }
//     }
//   }
//
//   OverlayEntry? _btnConsole;
//
//   OverlayEntry _createFloatingButton() {
//     return OverlayEntry(
//         builder: (BuildContext c) =>
//             _ConsoleFloatingButton(toolsStatus: _toolsStatus));
//   }
// }
