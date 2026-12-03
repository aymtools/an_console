import 'dart:async';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'console_theater.dart';
import 'widget/change_notifier_builder.dart';
import 'widget/draggable.dart';

part 'console_floating.dart';

part 'console_on_back_pressed.dart';

part 'console_route.dart';

part 'console_toast.dart';

part 'console_widget.dart';

/// 自定义控制台
class AnConsole {
  AnConsole._() {
    _hookOnBackPressed();
  }

  static final AnConsole _instance = AnConsole._();

  /// 全局唯一
  static AnConsole get instance => _instance;

  ConsoleOverlayController? _overlayController;

  // late final ConsoleNavigatorObserver _consoleObserver =
  //     ConsoleNavigatorObserver._instance;

  late final _OnBackPressedDispatcher _onBackPressedDispatcher =
      _hookedOnBackPressedDispatcher!;

  // late final ProxyManagerNavigatorObserver _navigatorObserver =
  //     ProxyManagerNavigatorObserver()..addObserver(_consoleObserver);

  // ProxyManagerNavigatorObserver get navigatorObserver {
  //   _hookOnBackPressed();
  //   return _navigatorObserver;
  // }

  final List<ConsoleRoute> _routes = [];

  NavigatorState? _navigator;

  /// 新增一个自定义控制台
  void addConsole(String title, Widget content) {
    _hookOnBackPressed();
    final route = _ConsoleRoutePage(
        name: title, title: Text(title, maxLines: 1), content: content);
    _routes.add(route);
  }

  // void addNotShowUpRoute(RoutePredicate predicate) {
  //   _hookOnBackPressed();
  //   // _doNotShowUp.add(predicate);
  //   _consoleObserver._fitter.add(predicate);
  // }

  bool _isEnable = () {
    bool flag = false;
    assert(() {
      flag = true;
      return true;
    }());
    return flag;
  }();

  /// 全局控制 可用性
  bool get isEnable => _isEnable;

  /// 工具的模式 1:一直启用 2:一直不启用  other:非release下启用
  set floatingMode(int mode) {
    switch (mode) {
      case 1:
        _isEnable = true;
        break;
      case 2:
        _isEnable = false;
        break;
      default:
        _isEnable = false;
        assert(() {
          _isEnable = true;
          return true;
        }());
    }
    if (_isEnable) {
      _show();
    } else {
      _hide();
    }
  }

  /// 跳转到新的页面
  static Future<T?> push<T>(String title, Widget content) {
    _assert();
    return _ConsoleRouteManager._instance.push(title, content);
  }

  /// 弹出最顶层页面
  static void pop([dynamic result]) {
    _assert();
    _ConsoleRouteManager._instance.pop(result);
  }

  /// 展示一个toast消息 不影响应用的toast 库中独立的
  static void showToast(String message) {
    _assert();
    _ConsoleToastQueue.instance.showToast(message);
  }

  /// 展示一个自定义对话框 不影响路由内容 库中独立的
  static Future<T> showCustomDialog<T>({
    String? title,
    required Widget content,
    String? okLabel,
    T? Function()? onTapOk,
    String? cancelLabel,
    T? Function()? onTapCancel,
  }) {
    _assert();
    return _ConsoleRouteManager._instance.showCustomDialog<T>(
        title: title,
        content: content,
        okLabel: okLabel,
        onTapOk: onTapOk,
        cancelLabel: cancelLabel,
        onTapCancel: onTapCancel);
  }

  /// 展示一个对话框 不影响路由内容 库中独立的
  static Future<bool> showConfirm({
    String? title,
    required String content,
    String? okLabel,
    String? cancelLabel,
  }) {
    _assert();

    return showCustomDialog<bool>(
        title: title,
        content: Text(content),
        okLabel: _getOkLabel(okLabel),
        onTapOk: () => true,
        cancelLabel: _getCancelLabel(cancelLabel),
        onTapCancel: () => false);
  }

  /// 展示一个列表选择器  不影响路由内容 库中独立的
  static Future<T> showOptionSelect<T>({
    String? title,
    required Iterable<T> options,
    required String Function(T option) displayToStr,
    T? selected,
    String? cancel,
  }) {
    _assert();
    return _ConsoleRouteManager._instance
        .showOptionSelect(
            title: title,
            options: options,
            displayToStr: (_, option) => displayToStr(option),
            selected: selected,
            cancel: cancel)
        .then((v) => v.option);
  }

  /// 展示一个多选的列表选择器  不影响路由内容 库中独立的
  static Future<List<T>> showOptionMultiSelect<T>({
    String? title,
    required Iterable<T> options,
    required String Function(T option) displayToStr,
    Iterable<T>? selected,
    String? confirmLabel,
  }) {
    _assert();
    return _ConsoleRouteManager._instance.showOptionMultiSelect(
        title: title,
        options: options,
        displayToStr: displayToStr,
        selected: selected,
        confirmLabel: _getOkLabel(confirmLabel));
  }

  /// 展示一个可输入的对话框 不影响路由内容 库中独立的 注意会拉起键盘影响布局
  static Future<String> showInputDialog({
    String? title,
    String? initialValue,
    String? hintText,
    String? okLabel,
    int? minLines,
    int? maxLines,
    int? maxLength,
    TextInputType? keyboardType,
  }) {
    _assert();
    final controller = TextEditingController(text: initialValue);
    final content = TextField(
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      maxLength: maxLength,
      keyboardType: keyboardType,
      decoration: InputDecoration(hintText: hintText),
    );

    return showCustomDialog<String>(
      title: title,
      content: content,
      okLabel: _getOkLabel(okLabel),
      onTapOk: () => controller.text,
    );
  }

  /// 展示一个列表选择器  不影响路由内容 库中独立的
  static Future<({int index, T option})> showSelectOption<T>({
    String? title,
    required Iterable<T> options,
    required String Function(int index, T option) displayToStr,
    T? selected,
    int? selectedIndex,
    String? cancel,
  }) async {
    _assert();
    return _ConsoleRouteManager._instance.showOptionSelect(
        title: title,
        options: options,
        displayToStr: displayToStr,
        selected: selected,
        selectedIndex: selectedIndex,
        cancel: cancel);
  }

  // /// 展示一个多选的列表选择器  不影响路由内容 库中独立的
  // static Future<List<({int index, T option})>> showSelectMultiOption<T>({
  //   String? title,
  //   required Iterable<T> options,
  //   required String Function(T option) displayToStr,
  //   Iterable<T>? selected,
  //   String? confirmLabel,
  // }) {
  //   _assert();
  //   return _ConsoleRouteManager._instance.showOptionMultiSelect(
  //       title: title,
  //       options: options,
  //       displayToStr: displayToStr,
  //       selected: selected,
  //       confirmLabel: _getOkLabel(confirmLabel));
  // }

  static String _getOkLabel(String? okLabel) {
    if (okLabel == null || okLabel.isEmpty) {
      final MaterialLocalizations localizations =
          MaterialLocalizations.of(instance._navigator!.context);
      okLabel = localizations.okButtonLabel;
    }
    return okLabel;
  }

  static String _getCancelLabel(String? cancelLabel) {
    if (cancelLabel == null || cancelLabel.isEmpty) {
      final MaterialLocalizations localizations =
          MaterialLocalizations.of(instance._navigator!.context);
      cancelLabel = localizations.cancelButtonLabel;
    }
    return cancelLabel;
  }

  static void _assert() {
    assert(instance.isEnable && instance._navigator != null);
  }

  /// 用来构建控制台的widget 可以切换theme等内容
  Widget Function(BuildContext context, Widget child) _consolesBuilder =
      (context, child) => child;

  /// 用来构建控制台的widget 可以设置 theme等内容
  set consolesBuilder(
          Widget Function(BuildContext context, Widget child) builder) =>
      _consolesBuilder = builder;

  Widget Function(BuildContext context, int index, ConsoleRoute route)
      _consoleRouteBuilder = (context, index, route) => route.content;

  void Function(List<ConsoleRoute>)? _routeHistoryChangeListener;

  /// 路由发生变动时的通知
  set routeHistoryChangeListener(void Function(List<ConsoleRoute>) listener) {
    if (_routeHistoryChangeListener == null) {
      _ConsoleRouteManager._instance.addListener(() {
        _routeHistoryChangeListener
            ?.call([..._ConsoleRouteManager._instance._routes]);
      });
    }
    _routeHistoryChangeListener = listener;
  }

  /// index >=0 时为在主页位置 -1为正常的路由中
  set consoleRouteBuilder(
          Widget Function(BuildContext context, int index, ConsoleRoute route)
              builder) =>
      _consoleRouteBuilder = builder;
}

/// 对控制台的overlay的控制器
class ConsoleOverlayController {
  final void Function() callClose;

  Future<bool> _willPop() async {
    if (await _ConsoleRouteManager._instance._willPop()) {
      return true;
    }
    callClose();
    return true;
  }

  ConsoleOverlayController({required this.callClose});
}
