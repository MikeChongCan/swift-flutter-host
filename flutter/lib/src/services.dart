import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter/widgets.dart';

import 'host.dart';
import 'text.dart';

/// Only the add-to-app presenter constructs replies to the native activity.
typedef ScreenReply = ScreenMessage Function(String json, bool finished);

/// Something that Swift asks for once and Flutter can do (DartService in Services.swift).
sealed class ServiceRequest {
  const ServiceRequest();

  factory ServiceRequest.read(WireReader reader, {ScreenReply? screenReply}) => switch (reader.u8()) {
    0 => HapticRequest(reader.u8()),
    1 => AnnouncementRequest(reader.string()),
    2 => DragOfferRequest(reader.string()),
    3 when screenReply != null => screenReply(reader.string(), false),
    4 when screenReply != null => screenReply(reader.string(), true),
    final kind => throw FormatException('unknown service $kind'),
  };

  /// For reports.
  String get name;

  /// False: this platform cannot do it. Flutter itself says nothing then.
  Future<bool> perform(SwiftHost host);
}

class HapticRequest extends ServiceRequest {
  const HapticRequest(this.kind);

  /// In the order of Swift's list.
  final int kind;
  static final _play = [
    HapticFeedback.lightImpact,
    HapticFeedback.mediumImpact,
    HapticFeedback.heavyImpact,
    HapticFeedback.selectionClick,
    HapticFeedback.successNotification,
    HapticFeedback.warningNotification,
    HapticFeedback.errorNotification,
  ];

  @override
  String get name => 'sensoryFeedback';

  @override
  Future<bool> perform(SwiftHost host) async {
    if (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS) return false;
    await _play[kind]();
    return true;
  }
}

class AnnouncementRequest extends ServiceRequest {
  const AnnouncementRequest(this.message);
  final String message;

  @override
  String get name => 'AccessibilityNotification';

  /// Android calls such messages outdated and asks for live regions, but its screen reader says them. Without a screen reader nothing happens.
  @override
  Future<bool> perform(SwiftHost host) async {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    await SemanticsService.sendAnnouncement(view, message, TextDirection.ltr);
    return true;
  }
}

class DragOfferRequest extends ServiceRequest {
  const DragOfferRequest(this.encoded);
  final String encoded;

  @override
  String get name => 'drag and drop across apps';

  @override
  Future<bool> perform(SwiftHost host) async => host.transfers.offer(encoded);
}

/// Delivered by the host that owns the batch, even on a reused engine.
class ScreenMessage extends ServiceRequest {
  const ScreenMessage(this.reply);
  final Future<void> Function() reply;

  @override
  String get name => 'Swift screen message';

  @override
  Future<bool> perform(SwiftHost host) async {
    await reply();
    return true;
  }
}
