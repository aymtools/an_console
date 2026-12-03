part of 'console.dart';

/// 控制台返回拦截分发器。
///
/// 除常规的 [didPopRoute] 外，还负责协调：
/// - Android 预测性返回手势（Predictive Back）；
/// - iOS / macOS 及移动端 Web 上的边缘侧滑返回手势。
class _OnBackPressedDispatcher with WidgetsBindingObserver {
  Future<bool> Function()? _willPop;
  final List<Future<bool> Function()> _willPops = [];

  /// 边缘侧滑返回的触发热区宽度（与 Cupertino 规范一致，默认 20dp）。
  static const double _kBackGestureWidth = 20.0;

  /// 触发侧滑返回的最小甩动速度（屏幕宽度的倍数/秒）。
  static const double _kMinFlingVelocity = 1.0;

  /// 标记当前是否正处于 Android 预测性返回手势流程中。
  bool _isPredictiveBackInProgress = false;

  /// 当前已挂载到宿主路由的本地历史条目，用于在控制台打开期间禁用底层路由返回手势。
  LocalHistoryEntry? _attachedLocalHistoryEntry;

  /// 标记是否已向 [GestureBinding.pointerRouter] 注册全局指针路由监听。
  bool _isPointerRouteAdded = false;

  /// 用于识别 iOS 边缘侧滑返回的水平拖拽识别器。
  HorizontalDragGestureRecognizer? _iosBackRecognizer;

  /// 当前一次边缘侧滑的累计逻辑水平位移（正值表示向返回方向滑动）。
  double _iosDragOffset = 0.0;

  /// 当前正在响应的边缘侧滑手势所属的视图 ID。
  int _iosActiveViewId = 0;

  /// 在指针按下时暂存、等待手势开始时读取的视图 ID。
  int? _iosPendingViewId;

  /// 已由上层边缘 Listener 优先处理过的指针 ID，用于在全局路由中去重。
  int? _iosHandledPointer;

  /// 当前是否存在任意有效的返回拦截回调。
  bool get _hasInterceptors => _willPops.isNotEmpty || _willPop != null;

  /// 判断当前运行环境是否需要启用 Cupertino 风格的边缘侧滑返回拦截。
  ///
  /// 包含原生 iOS / macOS，以及运行在 iOS 浏览器中的 Web 环境；
  /// 桌面端 Web 不启用系统级边缘侧滑（桌面 macOS 仅保留物理触控板/鼠标交互规则）。
  bool get _isCupertinoPlatform =>
      (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.macOS)) ||
      (kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  /// 注册一个返回拦截回调，并在首个拦截器加入时同步系统返回状态。
  void addWillPopCallback(Future<bool> Function() callback) {
    final wasActive = _hasInterceptors;
    _willPops.add(callback);
    if (!wasActive && _hasInterceptors) {
      _syncBackInterceptionState();
    }
  }

  /// 移除指定的返回拦截回调；当所有拦截器清空时重置预测性返回状态并恢复系统状态。
  void removerWillPopCallback(Future<bool> Function() callback) {
    _willPops.remove(callback);
    if (!_hasInterceptors) {
      _isPredictiveBackInProgress = false;
      _syncBackInterceptionState();
    }
  }

  _OnBackPressedDispatcher();

  /// 统一同步宿主路由拦截条目、Android 预测性返回状态与 Cupertino 边缘手势监听状态。
  void _syncBackInterceptionState() {
    _syncModalRoutePopBlocker();
    _syncFrameworkHandlesBack();
    _syncIosBackGestureListener();
  }

  /// 同步宿主当前顶层 [ModalRoute] 上的本地历史条目。
  ///
  /// 控制台打开期间通过 `impliesAppBarDismissal: false` 的 [LocalHistoryEntry]
  /// 使底层路由的 `willHandlePopInternally` 为 `true`（即 `popGestureEnabled == false`），
  /// 从而避免新版 Flutter 将预测性返回或侧滑手势同时分发给多个观察者时误弹出底层页面；
  /// 相比 `PopEntry`，`LocalHistoryEntry` 在 Flutter 3.22+ 各版本中签名完全兼容。
  void _syncModalRoutePopBlocker() {
    if (_hasInterceptors) {
      if (_attachedLocalHistoryEntry != null) {
        return;
      }
      final navigator = AnConsole.instance._navigator;
      if (navigator == null || !navigator.mounted) return;
      final currentRoute = _getCurrentModalRoute(navigator);
      if (currentRoute == null) {
        return;
      }
      late final LocalHistoryEntry entry;
      entry = LocalHistoryEntry(
        impliesAppBarDismissal: false,
        onRemove: () {
          if (identical(_attachedLocalHistoryEntry, entry)) {
            _attachedLocalHistoryEntry = null;
          }
        },
      );
      currentRoute.addLocalHistoryEntry(entry);
      _attachedLocalHistoryEntry = entry;
    } else {
      _detachModalRoutePopBlocker();
    }
  }

  /// 从此前挂载的宿主 [ModalRoute] 移除本地历史条目。
  void _detachModalRoutePopBlocker() {
    final entry = _attachedLocalHistoryEntry;
    if (entry != null) {
      _attachedLocalHistoryEntry = null;
      try {
        entry.remove();
      } catch (_) {}
    }
  }

  /// 获取指定 [NavigatorState] 当前位于栈顶的 [ModalRoute]。
  ModalRoute<dynamic>? _getCurrentModalRoute(NavigatorState navigator) {
    ModalRoute<dynamic>? currentRoute;
    try {
      navigator.popUntil((route) {
        if (route is ModalRoute<dynamic>) {
          currentRoute = route;
        }
        return true;
      });
    } catch (_) {}
    return currentRoute;
  }

  /// 同步 Android 原生层“框架是否接管返回手势”的状态。
  ///
  /// 仅在原生 Android 平台生效（Web 端及非 Android 平台无需通知系统）。
  /// 优先通过当前 Navigator Overlay 派发 [NavigationNotification]，
  /// 以便与宿主页面中的 [PopScope] 正确协同，避免控制台关闭后意外覆盖宿主路由的拦截状态。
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
          // 控制台无拦截器时，仍需保留底层路由自身 PopScope(canPop: false) 的拦截状态
          final hasBlockingRoute = _hasCurrentRouteBlockingPop(overlayContext);
          NavigationNotification(canHandlePop: hasBlockingRoute)
              .dispatch(overlayContext);
          return;
        }
      }
      SystemNavigator.setFrameworkHandlesBack(false);
    }
  }

  /// 检查当前宿主界面中是否存在阻断返回的 [PopScope]（即 `canPop == false`）。
  ///
  /// 遍历 Element 树时跳过控制台自身组件，且不注册 InheritedWidget 依赖。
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

  /// 按当前拦截状态与平台类型，动态注册或注销 iOS 边缘侧滑的全局指针路由及识别器。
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

  /// 判断当前指针按下事件是否满足 iOS 边缘侧滑返回的触发条件。
  bool _shouldHandleIosPointer(PointerDownEvent event) {
    if (!_hasInterceptors || !_isCupertinoPlatform) {
      return false;
    }
    // Web 环境下忽略鼠标拖拽，避免桌面浏览器用鼠标在左侧边缘拖拽时误触发返回
    if (kIsWeb && event.kind == PointerDeviceKind.mouse) {
      return false;
    }
    return _isInStartEdgeArea(event.position, event.viewId);
  }

  /// 由控制台顶层边缘 [Listener] 调用，在子级横向滚动组件之前将指针加入手势竞技场。
  ///
  /// 同时记录 [_iosHandledPointer]，防止随后的全局指针路由重复添加同一指针。
  void _handleEdgePointerDown(PointerDownEvent event) {
    if (!_shouldHandleIosPointer(event)) {
      return;
    }
    _iosHandledPointer = event.pointer;
    _iosPendingViewId = event.viewId;
    _ensureIosBackRecognizer().addPointer(event);
  }

  /// 全局指针路由回调，作为 [_handleEdgePointerDown] 未覆盖区域时的兜底入口。
  void _handlePointerEvent(PointerEvent event) {
    if (event is! PointerDownEvent) {
      return;
    }
    // 若已由顶层边缘 Listener 处理过该指针，则消费标记并跳过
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

  /// 懒加载并配置用于识别 iOS 边缘侧滑的 [HorizontalDragGestureRecognizer]。
  HorizontalDragGestureRecognizer _ensureIosBackRecognizer() {
    return _iosBackRecognizer ??=
        HorizontalDragGestureRecognizer(debugOwner: this)
          ..onStart = _handleIosDragStart
          ..onUpdate = _handleIosDragUpdate
          ..onEnd = _handleIosDragEnd
          ..onCancel = _handleIosDragCancel;
  }

  /// 获取当前界面的文字排版方向（LTR 或 RTL），用于确定边缘侧滑的起始边与滑动正方向。
  ///
  /// 通过 `getElementForInheritedWidgetOfExactType` 读取，避免在非 build 阶段建立依赖关系。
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

  /// 获取指定视图的逻辑宽度与左右安全区内边距。
  ///
  /// 优先从上下文 [MediaQuery] 读取；若上下文不可用，则回退至底层 [PlatformDispatcher] 视图指标。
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

  /// 判断触点是否落在当前布局方向对应的屏幕起始边缘热区内。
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

  /// 将屏幕水平位移/速度转换为语义方向（LTR 向右为正，RTL 向左为正）。
  double _convertToLogical(double value) {
    return switch (_getTextDirection()) {
      TextDirection.rtl => -value,
      TextDirection.ltr => value,
    };
  }

  /// iOS 边缘拖拽手势开始：重置累计位移并锁定当前视图 ID。
  void _handleIosDragStart(DragStartDetails details) {
    _iosDragOffset = 0.0;
    _iosActiveViewId = _iosPendingViewId ?? 0;
  }

  /// iOS 边缘拖拽手势更新：累计逻辑方向上的滑动距离。
  void _handleIosDragUpdate(DragUpdateDetails details) {
    _iosDragOffset += _convertToLogical(details.primaryDelta ?? 0.0);
  }

  /// iOS 边缘拖拽手势结束：依据滑动速度与位移比例判定是否触发返回。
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

    // 速度达到阈值时根据方向决定是否返回；否则仅当拖动超过屏幕一半宽度时触发返回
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

  /// iOS 边缘拖拽手势被取消（例如由点击或其他手势胜出）时清理临时状态。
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

  /// 拦截 Android 预测性返回手势开始事件：存在拦截器时返回 `true` 表示接管本次手势。
  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (!_hasInterceptors) {
      return false;
    }
    _isPredictiveBackInProgress = true;
    return true;
  }

  /// 处理 Android 预测性返回手势进度更新：手势进行期间保持接管状态。
  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    // Keep consuming predictive back updates while active.
  }

  /// 处理 Android 预测性返回手势提交事件：结束手势状态并分发至 [didPopRoute] 执行返回拦截逻辑。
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

  /// 处理 Android 预测性返回手势取消事件：重置进行中标记。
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
