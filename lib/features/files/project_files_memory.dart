import 'dart:math' as math;

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show listEquals;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../hosts/hosts_controller.dart';

/// Where the person left a project's files: paths and positions only, never
/// contents or drafts.
final class ProjectFilesPlace {
  const ProjectFilesPlace({
    this.folders = const [],
    this.scroll = 0,
    this.tabs = const [],
    this.active,
    this.query = '',
  });

  final List<String> folders;
  final double scroll;

  /// The open tabs in their order.
  final List<String> tabs;
  final String? active;
  final String query;
}

/// Remembers, while the app runs, where each project's files were left (#786),
/// by server binding and project root. A server that is removed or changes its
/// address leaves nothing.
final class ProjectFilesMemory {
  ProjectFilesMemory(this._hosts) {
    _hosts.addListener(_prune);
  }

  static const maxProjects = 8;
  static const maxTabs = 20;

  /// Each is one read, one after another, when the tree opens.
  static const maxFolders = 50;
  static const maxQuery = 200;

  final HostsController _hosts;

  /// The project used last is the last one.
  final _projects = <_Project>[];

  /// The place of one project; the Files dialog and the [sidebar], which can
  /// be on screen together, each keep their own.
  ProjectFilesSlot slot(
    EndpointProfile profile,
    String root, {
    bool sidebar = false,
  }) => ProjectFilesSlot._(this, profile, root, sidebar);

  _Project? _find(EndpointProfile profile, String root) {
    for (final project in _projects) {
      if (project.root == root && project.profile.sameBinding(profile)) {
        return project;
      }
    }
    return null;
  }

  void _keep(ProjectFilesSlot slot, ProjectFilesPlace place) {
    if (_gone(slot._profile)) return;
    final project =
        _find(slot._profile, slot._root) ?? _Project(slot._profile, slot._root);
    _projects
      ..remove(project)
      ..add(project);
    if (_projects.length > maxProjects) _projects.removeAt(0);
    final drop = place.tabs.length - maxTabs;
    final tabs = [...place.tabs];
    for (var i = 0; i < drop; i++) {
      tabs.removeAt(tabs.first == place.active ? 1 : 0);
    }
    project.places[slot._sidebar] = ProjectFilesPlace(
      folders: _lastFolders(place.folders),
      scroll: place.scroll,
      tabs: tabs,
      active: place.active,
      query: place.query.length > maxQuery ? '' : place.query,
    );
  }

  /// The folders opened last, each with the open ones above it: without them
  /// it would not show.
  static List<String> _lastFolders(List<String> folders) {
    if (folders.length <= maxFolders) return folders;
    final kept = <String>{};
    for (final folder in folders.reversed) {
      final needed = [
        for (final other in folders)
          if (!kept.contains(other) &&
              (other == folder || folder.startsWith('$other/')))
            other,
      ];
      if (kept.length + needed.length <= maxFolders) kept.addAll(needed);
    }
    return folders.where(kept.contains).toList();
  }

  bool _gone(EndpointProfile profile) {
    for (final saved in _hosts.profiles) {
      if (saved.id == profile.id) return !saved.sameBinding(profile);
    }
    // One missing while the saved servers could not all be read may be back.
    return _hosts.complete;
  }

  void _prune() => _projects.removeWhere((project) => _gone(project.profile));

  void dispose() => _hosts.removeListener(_prune);
}

final class _Project {
  _Project(this.profile, this.root);
  final EndpointProfile profile;
  final String root;
  final places = <bool, ProjectFilesPlace>{};
}

/// One project's place in a [ProjectFilesMemory].
final class ProjectFilesSlot {
  const ProjectFilesSlot._(
    this._memory,
    this._profile,
    this._root,
    this._sidebar,
  );
  final ProjectFilesMemory _memory;
  final EndpointProfile _profile;
  final String _root;
  final bool _sidebar;

  ProjectFilesPlace? get place =>
      _memory._find(_profile, _root)?.places[_sidebar];
  void keep(ProjectFilesPlace place) => _memory._keep(this, place);
}

/// The tree's place on screen (#786), the only one kept of it: put back where
/// it was left once its folders are read, kept under the eyes while rows
/// arrive above, also when something else is shown in its place, and the
/// person's as soon as they take it over.
class ProjectTreeScroll {
  /// Starts at [start], where the tree was left, unless it will [restore]
  /// nothing because a linked file is to be shown.
  ProjectTreeScroll(
    double? start, {
    this.restoring = false,
    bool restore = true,
  }) : _left = start ?? 0,
       _pending = restore && start != null && start > 0 ? start : null {
    controller.addListener(() => _offset = controller.offset);
  }

  late final ScrollController controller = _TreeController(
    () => _offset,
    onDetach: (position) {
      _measure(position);
      _offset = position.pixels;
    },
  );
  final double _left;
  double? _pending;
  double _offset = 0;

  /// The folders left open are still being read: their rows move the others.
  bool restoring;

  /// A folder or file waits to be scrolled to.
  bool revealPending = false;

  List<String> _rows = const [];
  EdgeInsets _padding = EdgeInsets.zero;
  double _rowHeight = 0;
  double? _press;
  int _layout = 0;
  bool _shown = false;

  /// Where the tree is, also while it is not on screen; where it was left
  /// when it has not been shown.
  double get offset => _shown ? _pending ?? _offset : _left;

  /// The tree is about to show [rows], all of one height, within [padding].
  /// What is on screen stays there when rows come or go above it. Answers a
  /// number that changes with the rows: the list, which is not laid out again
  /// when only rows off screen change, needs it to take the new place.
  int rows(List<String> rows, EdgeInsets padding) {
    if (listEquals(rows, _rows)) return _layout;
    if (rows.length > 1) _shown = true;
    _keepInPlace(rows);
    _rows = rows;
    _padding = padding;
    return ++_layout;
  }

  void _measure(ScrollPosition position) {
    // A list that fits the screen tells nothing of its rows.
    if (!position.hasContentDimensions || position.maxScrollExtent <= 0) return;
    _rowHeight =
        (position.maxScrollExtent +
            position.viewportDimension -
            _padding.vertical) /
        _rows.length;
  }

  void _keepInPlace(List<String> rows) {
    final position = controller.hasClients ? controller.position : null;
    if (position != null) _measure(position);
    final at = position?.pixels ?? _offset;
    if (_rowHeight <= 0 || (at <= 0 && _press == null)) return;
    // The row under the finger, else the first one on screen.
    final first = ((at + (_press ?? 0) - _padding.top) / _rowHeight).floor();
    final places = {for (final (i, row) in rows.indexed) row: i};
    for (var i = math.max(first, 0); i < _rows.length; i++) {
      final now = places[_rows[i]];
      if (now == null) continue;
      final moved = (now - i) * _rowHeight;
      _offset = math.max(0, at + moved);
      position?.correctBy(_offset - at);
      return;
    }
  }

  /// To call after a frame; does nothing before the tree is [ready].
  void settle({required bool ready}) {
    final target = _pending;
    if (target == null || !ready || !controller.hasClients) return;
    _pending = null;
    controller.jumpTo(math.min(target, controller.position.maxScrollExtent));
  }

  /// Something else is to be shown in the tree than where it was left.
  void forget() => _pending = null;

  void toTop() {
    forget();
    _offset = 0;
    if (controller.hasClients) controller.jumpTo(0);
  }

  /// The person uses the tree on screen: nothing moves it for them any more.
  void takeOver() {
    if (!controller.hasClients) return;
    forget();
    restoring = false;
    revealPending = false;
  }

  /// A finger is down at [y] of the tree, or up when null: its row stays.
  void press(double? y) {
    _press = y;
    if (y != null) takeOver();
  }

  void dispose() => controller.dispose();
}

/// Starts each list it is given where the tree is then.
class _TreeController extends ScrollController {
  _TreeController(this._start, {super.onDetach})
    : super(keepScrollOffset: false);
  final double Function() _start;

  @override
  double get initialScrollOffset => _start();
}
