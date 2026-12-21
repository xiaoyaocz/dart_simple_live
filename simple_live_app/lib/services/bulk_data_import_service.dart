import 'dart:async';

import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/models/db/history.dart';
import 'package:simple_live_app/modules/follow_user/follow_tag_membership.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/services/follow_sync_merge.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

enum BulkDataScale {
  normal,
  medium,
  large,
  huge,
}

class BulkDataPolicy {
  final int count;
  final BulkDataScale scale;
  final int dbBatchSize;
  final int yieldEvery;

  const BulkDataPolicy({
    required this.count,
    required this.scale,
    required this.dbBatchSize,
    required this.yieldEvery,
  });

  bool get shouldYield => yieldEvery > 0;

  String get label {
    switch (scale) {
      case BulkDataScale.normal:
        return "normal";
      case BulkDataScale.medium:
        return "medium";
      case BulkDataScale.large:
        return "large";
      case BulkDataScale.huge:
        return "huge";
    }
  }
}

class BulkImportResult {
  final int total;
  final int imported;
  final int skipped;
  final BulkDataPolicy policy;

  const BulkImportResult({
    required this.total,
    required this.imported,
    required this.skipped,
    required this.policy,
  });

  String get logSummary =>
      "total=$total imported=$imported skipped=$skipped scale=${policy.label}";
}

class BulkDataImportService {
  static const int mediumThreshold = 300;
  static const int largeThreshold = 1000;
  static const int hugeThreshold = 3000;

  static BulkDataPolicy policyForCount(int count) {
    if (count > hugeThreshold) {
      return BulkDataPolicy(
        count: count,
        scale: BulkDataScale.huge,
        dbBatchSize: 200,
        yieldEvery: 100,
      );
    }
    if (count > largeThreshold) {
      return BulkDataPolicy(
        count: count,
        scale: BulkDataScale.large,
        dbBatchSize: 400,
        yieldEvery: 200,
      );
    }
    if (count > mediumThreshold) {
      return BulkDataPolicy(
        count: count,
        scale: BulkDataScale.medium,
        dbBatchSize: 800,
        yieldEvery: 300,
      );
    }
    return BulkDataPolicy(
      count: count,
      scale: BulkDataScale.normal,
      dbBatchSize: 1200,
      yieldEvery: 0,
    );
  }

  static bool isLargeDataCount(int count) => count > mediumThreshold;

  static Future<void> yieldIfNeeded(
    BulkDataPolicy policy,
    int processed,
  ) async {
    if (!policy.shouldYield || processed <= 0) {
      return;
    }
    if (processed % policy.yieldEvery == 0) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  static Future<BulkImportResult> importFollowUsers(
    dynamic rawUsers, {
    bool overwrite = false,
    bool syncTagsFromUserField = false,
    SyncProgressCallback? onProgress,
  }) async {
    if (rawUsers is! List) {
      final policy = policyForCount(0);
      return BulkImportResult(
        total: 0,
        imported: 0,
        skipped: 0,
        policy: policy,
      );
    }
    final policy = policyForCount(rawUsers.length);
    onProgress?.call(SyncProgress(
      stage: "导入关注",
      current: 0,
      total: rawUsers.length,
      message: "正在解析关注 0/${rawUsers.length}",
    ));
    final users = <FollowUser>[];
    final tagNamesByUserId = <String, List<String>>{};
    var skipped = 0;
    var processed = 0;
    for (final item in rawUsers) {
      processed++;
      if (item is! Map) {
        skipped++;
        await yieldIfNeeded(policy, processed);
        continue;
      }
      try {
        final json = Map<String, dynamic>.from(item);
        final user = FollowUser.fromJson(json);
        if (user.id.isEmpty || user.roomId.isEmpty || user.siteId.isEmpty) {
          skipped++;
        } else {
          users.add(user);
          tagNamesByUserId[user.id] =
              FollowSyncMerge.tagNamesFromFollowJson(json);
        }
      } catch (e) {
        skipped++;
        Log.d("跳过异常关注项: $e");
      }
      await yieldIfNeeded(policy, processed);
      _notifyProgress(
        onProgress,
        stage: "导入关注",
        current: processed,
        total: rawUsers.length,
        verb: "解析",
      );
    }
    if (overwrite) {
      await DBService.instance.followBox.clear();
    }
    await _putFollows(users, policy, onProgress: onProgress);
    await _applyFollowTagNames(
      users,
      tagNamesByUserId,
      policy,
      overwrite: overwrite,
      onProgress: onProgress,
    );
    final result = BulkImportResult(
      total: rawUsers.length,
      imported: users.length,
      skipped: skipped,
      policy: policy,
    );
    Log.i("批量导入关注完成：${result.logSummary}");
    return result;
  }

  static Future<int> syncTagsFromFollowUsers(
      Iterable<FollowUser> users, BulkDataPolicy policy,
      {SyncProgressCallback? onProgress}) async {
    final list = users.toList();
    await _applyFollowTagNames(
      list,
      const {},
      policy,
      overwrite: false,
      onProgress: onProgress,
    );
    return DBService.instance.getFollowTagList().length;
  }

  /// 将导入载荷中的完整标签名写入关系表，并同步旧字段主标签。
  static Future<void> _applyFollowTagNames(
    List<FollowUser> users,
    Map<String, List<String>> tagNamesByUserId,
    BulkDataPolicy policy, {
    required bool overwrite,
    SyncProgressCallback? onProgress,
  }) async {
    if (users.isEmpty) {
      return;
    }
    final tags = DBService.instance.getFollowTagList();
    final tagsByName = <String, FollowUserTag>{};
    for (final tag in tags) {
      if (FollowSyncMerge.isRealTagName(tag.tag)) {
        tagsByName[FollowSyncMerge.normalizeTagName(tag.tag)] = tag;
      }
    }

    final changedTags = <String, FollowUserTag>{};
    final total = users.length;
    var processed = 0;

    if (overwrite) {
      final importedIds = users.map((item) => item.id).toSet();
      for (final tag in tags) {
        final before = tag.userId.length;
        tag.userId.removeWhere(importedIds.contains);
        if (tag.userId.length != before) {
          changedTags[tag.id] = tag;
        }
      }
    }
    final tagMemberIds = <String, Set<String>>{
      for (final tag in tags) tag.id: tag.userId.toSet(),
    };

    for (final user in users) {
      processed++;
      final names = tagNamesByUserId[user.id] ??
          FollowSyncMerge.tagNamesFromFollowJson(user.toJson());

      for (final name in names) {
        var tag = tagsByName[name];
        if (tag == null) {
          tag = await DBService.instance.addFollowTag(name);
          if (tag == null) {
            continue;
          }
          tags.add(tag);
          tagsByName[name] = tag;
          tagMemberIds[tag.id] = <String>{};
        }
        final members = tagMemberIds[tag.id]!;
        if (members.add(user.id)) {
          tag.userId.add(user.id);
          changedTags[tag.id] = tag;
        }
      }

      await yieldIfNeeded(policy, processed);
      _notifyProgress(
        onProgress,
        stage: "同步标签",
        current: processed,
        total: total,
        verb: "整理",
      );
    }

    final primaryTagIndex = FollowTagMembership.primaryTagNameIndex(tags);
    final primaryChangedFollows = <FollowUser>[];
    for (final user in users) {
      final primary =
          primaryTagIndex[user.id] ?? FollowTagMembership.defaultTagName;
      if (user.tag != primary) {
        user.tag = primary;
        primaryChangedFollows.add(user);
      }
    }

    if (changedTags.isNotEmpty) {
      await _putTags(changedTags.values, policy, onProgress: onProgress);
    }
    if (primaryChangedFollows.isNotEmpty) {
      await _putFollows(
        primaryChangedFollows,
        policy,
        onProgress: onProgress,
      );
    }
  }

  static Future<void> _syncPrimaryTagNames(
    Set<String> followIds,
    List<FollowUserTag> tags,
    BulkDataPolicy policy, {
    SyncProgressCallback? onProgress,
  }) async {
    if (followIds.isEmpty) {
      return;
    }
    final primaryIndex = FollowTagMembership.primaryTagNameIndex(tags);
    final changed = <FollowUser>[];
    for (final id in followIds) {
      final follow = DBService.instance.followBox.get(id);
      if (follow == null) {
        continue;
      }
      final primary = primaryIndex[id] ?? FollowTagMembership.defaultTagName;
      if (follow.tag != primary) {
        follow.tag = primary;
        changed.add(follow);
      }
    }
    if (changed.isNotEmpty) {
      await _putFollows(changed, policy, onProgress: onProgress);
    }
  }

  static Future<BulkImportResult> importFollowTags(
    dynamic rawTags, {
    bool overwrite = false,
    SyncProgressCallback? onProgress,
  }) async {
    if (rawTags is! List) {
      final policy = policyForCount(0);
      return BulkImportResult(
        total: 0,
        imported: 0,
        skipped: 0,
        policy: policy,
      );
    }
    final policy = policyForCount(rawTags.length);
    onProgress?.call(SyncProgress(
      stage: "导入标签",
      current: 0,
      total: rawTags.length,
      message: "正在解析标签 0/${rawTags.length}",
    ));
    final tags = <FollowUserTag>[];
    var skipped = 0;
    var processed = 0;
    for (final item in rawTags) {
      processed++;
      if (item is! Map) {
        skipped++;
        await yieldIfNeeded(policy, processed);
        continue;
      }
      try {
        final tag = FollowUserTag.fromJson(Map<String, dynamic>.from(item));
        if (tag.id.isEmpty || tag.tag.isEmpty) {
          skipped++;
        } else {
          tags.add(tag);
        }
      } catch (e) {
        skipped++;
        Log.d("跳过异常标签项: $e");
      }
      await yieldIfNeeded(policy, processed);
      _notifyProgress(
        onProgress,
        stage: "导入标签",
        current: processed,
        total: rawTags.length,
        verb: "解析",
      );
    }
    final affectedFollowIds = <String>{};
    for (final tag in tags) {
      affectedFollowIds.addAll(tag.userId);
    }

    List<FollowUserTag> persistedTags;
    if (overwrite) {
      await DBService.instance.tagBox.clear();
      persistedTags = tags;
    } else {
      final localTags = DBService.instance.getFollowTagList();
      for (final local in localTags) {
        final sameIdentity = tags.any((incoming) {
          return incoming.id == local.id ||
              FollowSyncMerge.normalizeTagName(incoming.tag) ==
                  FollowSyncMerge.normalizeTagName(local.tag);
        });
        if (sameIdentity) {
          affectedFollowIds.addAll(local.userId);
        }
      }
      persistedTags = FollowSyncMerge.mergeTags(
        localTags: localTags,
        incomingTags: tags,
      );
    }
    await _putTags(persistedTags, policy, onProgress: onProgress);
    await _syncPrimaryTagNames(
      affectedFollowIds,
      persistedTags,
      policy,
      onProgress: onProgress,
    );
    final result = BulkImportResult(
      total: rawTags.length,
      imported: tags.length,
      skipped: skipped,
      policy: policy,
    );
    Log.i("批量导入标签完成：${result.logSummary}");
    return result;
  }

  static Future<BulkImportResult> importHistories(
    dynamic rawHistories, {
    bool overwrite = false,
    SyncProgressCallback? onProgress,
  }) async {
    if (rawHistories is! List) {
      final policy = policyForCount(0);
      return BulkImportResult(
        total: 0,
        imported: 0,
        skipped: 0,
        policy: policy,
      );
    }
    final policy = policyForCount(rawHistories.length);
    onProgress?.call(SyncProgress(
      stage: "导入历史",
      current: 0,
      total: rawHistories.length,
      message: "正在整理历史 0/${rawHistories.length}",
    ));
    if (overwrite) {
      await DBService.instance.historyBox.clear();
    }
    final existing = overwrite
        ? <String, History>{}
        : {
            for (final entry in DBService.instance.historyBox.toMap().entries)
              entry.key.toString(): entry.value,
          };
    final pending = <String, History>{};
    var skipped = 0;
    var imported = 0;
    var processed = 0;
    for (final item in rawHistories) {
      processed++;
      if (item is! Map) {
        skipped++;
        await yieldIfNeeded(policy, processed);
        continue;
      }
      try {
        final history = History.fromJson(Map<String, dynamic>.from(item));
        if (history.id.isEmpty ||
            history.roomId.isEmpty ||
            history.siteId.isEmpty) {
          skipped++;
          await yieldIfNeeded(policy, processed);
          continue;
        }
        final old = existing[history.id];
        if (!overwrite &&
            old != null &&
            old.updateTime.isAfter(history.updateTime)) {
          await yieldIfNeeded(policy, processed);
          continue;
        }
        existing[history.id] = history;
        pending[history.id] = history;
        imported++;
      } catch (e) {
        skipped++;
        Log.d("跳过异常历史项: $e");
      }
      await yieldIfNeeded(policy, processed);
      _notifyProgress(
        onProgress,
        stage: "导入历史",
        current: processed,
        total: rawHistories.length,
        verb: "整理",
      );
    }
    await _putHistories(pending.values, policy, onProgress: onProgress);
    final result = BulkImportResult(
      total: rawHistories.length,
      imported: imported,
      skipped: skipped,
      policy: policy,
    );
    Log.i("批量导入历史完成：${result.logSummary}");
    return result;
  }

  static Future<BulkImportResult> importShieldValues(
    dynamic rawValues, {
    bool overwrite = false,
    SyncProgressCallback? onProgress,
  }) async {
    if (rawValues is! List) {
      final policy = policyForCount(0);
      return BulkImportResult(
        total: 0,
        imported: 0,
        skipped: 0,
        policy: policy,
      );
    }
    final policy = policyForCount(rawValues.length);
    onProgress?.call(SyncProgress(
      stage: "导入屏蔽词",
      current: 0,
      total: rawValues.length,
      message: "正在整理屏蔽词 0/${rawValues.length}",
    ));
    if (overwrite) {
      await AppSettingsController.instance.clearShieldList();
    }
    final values = <String>{};
    var skipped = 0;
    var processed = 0;
    for (final item in rawValues) {
      processed++;
      final value = item.toString().trim();
      if (value.isEmpty) {
        skipped++;
      } else {
        values.add(value);
      }
      await yieldIfNeeded(policy, processed);
      _notifyProgress(
        onProgress,
        stage: "导入屏蔽词",
        current: processed,
        total: rawValues.length,
        verb: "整理",
      );
    }
    await _putShieldValues(values, policy, onProgress: onProgress);
    AppSettingsController.instance.refreshShieldData();
    final result = BulkImportResult(
      total: rawValues.length,
      imported: values.length,
      skipped: skipped,
      policy: policy,
    );
    Log.i("批量导入屏蔽词完成：${result.logSummary}");
    return result;
  }

  static Future<void> _putFollows(
      Iterable<FollowUser> users, BulkDataPolicy policy,
      {SyncProgressCallback? onProgress}) async {
    final buffer = <String, FollowUser>{};
    final total = users.length;
    var written = 0;
    for (final user in users) {
      buffer[user.id] = user;
      if (buffer.length >= policy.dbBatchSize) {
        await DBService.instance.followBox.putAll(buffer);
        written += buffer.length;
        buffer.clear();
        _notifyProgress(
          onProgress,
          stage: "写入关注",
          current: written,
          total: total,
          verb: "写入",
          force: true,
        );
        await Future<void>.delayed(Duration.zero);
      }
    }
    if (buffer.isNotEmpty) {
      await DBService.instance.followBox.putAll(buffer);
      written += buffer.length;
      _notifyProgress(
        onProgress,
        stage: "写入关注",
        current: written,
        total: total,
        verb: "写入",
        force: true,
      );
    }
  }

  static Future<void> _putTags(
      Iterable<FollowUserTag> tags, BulkDataPolicy policy,
      {SyncProgressCallback? onProgress}) async {
    final buffer = <String, FollowUserTag>{};
    final total = tags.length;
    var written = 0;
    for (final tag in tags) {
      buffer[tag.id] = tag;
      if (buffer.length >= policy.dbBatchSize) {
        await DBService.instance.tagBox.putAll(buffer);
        written += buffer.length;
        buffer.clear();
        _notifyProgress(
          onProgress,
          stage: "写入标签",
          current: written,
          total: total,
          verb: "写入",
          force: true,
        );
        await Future<void>.delayed(Duration.zero);
      }
    }
    if (buffer.isNotEmpty) {
      await DBService.instance.tagBox.putAll(buffer);
      written += buffer.length;
      _notifyProgress(
        onProgress,
        stage: "写入标签",
        current: written,
        total: total,
        verb: "写入",
        force: true,
      );
    }
  }

  static Future<void> _putHistories(
      Iterable<History> histories, BulkDataPolicy policy,
      {SyncProgressCallback? onProgress}) async {
    final buffer = <String, History>{};
    final total = histories.length;
    var written = 0;
    for (final history in histories) {
      buffer[history.id] = history;
      if (buffer.length >= policy.dbBatchSize) {
        await DBService.instance.historyBox.putAll(buffer);
        written += buffer.length;
        buffer.clear();
        _notifyProgress(
          onProgress,
          stage: "写入历史",
          current: written,
          total: total,
          verb: "写入",
          force: true,
        );
        await Future<void>.delayed(Duration.zero);
      }
    }
    if (buffer.isNotEmpty) {
      await DBService.instance.historyBox.putAll(buffer);
      written += buffer.length;
      _notifyProgress(
        onProgress,
        stage: "写入历史",
        current: written,
        total: total,
        verb: "写入",
        force: true,
      );
    }
  }

  static Future<void> _putShieldValues(
      Iterable<String> values, BulkDataPolicy policy,
      {SyncProgressCallback? onProgress}) async {
    final buffer = <String, String>{};
    final total = values.length;
    var written = 0;
    for (final value in values) {
      buffer[value] = value;
      if (buffer.length >= policy.dbBatchSize) {
        await LocalStorageService.instance.shieldBox.putAll(buffer);
        written += buffer.length;
        buffer.clear();
        _notifyProgress(
          onProgress,
          stage: "写入屏蔽词",
          current: written,
          total: total,
          verb: "写入",
          force: true,
        );
        await Future<void>.delayed(Duration.zero);
      }
    }
    if (buffer.isNotEmpty) {
      await LocalStorageService.instance.shieldBox.putAll(buffer);
      written += buffer.length;
      _notifyProgress(
        onProgress,
        stage: "写入屏蔽词",
        current: written,
        total: total,
        verb: "写入",
        force: true,
      );
    }
  }

  static void _notifyProgress(
    SyncProgressCallback? onProgress, {
    required String stage,
    required int current,
    required int total,
    required String verb,
    bool force = false,
  }) {
    if (onProgress == null || total <= 0) {
      return;
    }
    if (!force && current < total && current % 100 != 0) {
      return;
    }
    onProgress(SyncProgress(
      stage: stage,
      current: current,
      total: total,
      message: "$verb $current/$total",
    ));
  }
}
