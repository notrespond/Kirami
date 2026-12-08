import 'dart:ui' show Size;

import '../core/content/content_text.dart';

class InteractiveHistoryNode {
  const InteractiveHistoryNode({
    required this.nodeId,
    required this.title,
    required this.cid,
  });

  final int nodeId;
  final String title;
  final int cid;

  factory InteractiveHistoryNode.fromJson(Map<String, dynamic> json) =>
      InteractiveHistoryNode(
        nodeId: _asInt(json['node_id']),
        title: json['title']?.toString() ?? '',
        cid: _asInt(json['cid']),
      );
}

class InteractivePlayerMeta {
  const InteractivePlayerMeta({
    required this.graphVersion,
    this.historyNode,
    this.mark = 0,
    this.msg = '',
  });

  final int graphVersion;
  final InteractiveHistoryNode? historyNode;
  final int mark;
  final String msg;

  factory InteractivePlayerMeta.fromJson(Map<String, dynamic> json) {
    final interaction = _asMap(json['interaction']);
    final rawHistory = interaction['history_node'];
    return InteractivePlayerMeta(
      graphVersion: _asInt(interaction['graph_version']),
      historyNode: rawHistory is Map
          ? InteractiveHistoryNode.fromJson(Map<String, dynamic>.from(rawHistory))
          : null,
      mark: _asInt(interaction['mark']),
      msg: interaction['msg']?.toString() ?? '',
    );
  }
}

class InteractiveChoice {
  const InteractiveChoice({
    required this.id,
    required this.questionId,
    required this.edgeId,
    required this.cid,
    required this.option,
    this.platformAction = '',
    this.nativeAction = '',
    this.condition = '',
    this.isDefault = false,
    this.isHidden = false,
    this.x,
    this.y,
    this.textAlign = 0,
  });

  final int id;
  final int questionId;
  final int edgeId;
  final int cid;
  final String option;
  final String platformAction;
  final String nativeAction;
  final String condition;
  final bool isDefault;
  final bool isHidden;
  final double? x;
  final double? y;
  final int textAlign;

  factory InteractiveChoice.fromJson(
    Map<String, dynamic> json, {
    int fallbackQuestionId = 0,
  }) {
    final rawId = _asInt(json['id']);
    final rawEdgeId = _asInt(json['edge_id'], fallback: rawId);
    final rawQuestionId = _asInt(
      json['question_id'],
      fallback: fallbackQuestionId,
    );
    return InteractiveChoice(
      id: rawId,
      questionId: rawQuestionId,
      edgeId: rawEdgeId > 0 ? rawEdgeId : rawId,
      cid: _asInt(json['cid']),
      option: json['option']?.toString().trim() ?? '',
      platformAction: json['platform_action']?.toString() ?? '',
      nativeAction: json['native_action']?.toString() ?? '',
      condition: json['condition']?.toString() ?? '',
      isDefault: _asInt(json['is_default']) == 1,
      isHidden: _asInt(json['is_hidden']) == 1,
      x: _asNullableDouble(json['x']),
      y: _asNullableDouble(json['y']),
      textAlign: _asInt(json['text_align']),
    );
  }
}

class InteractiveQuestion {
  const InteractiveQuestion({
    required this.id,
    required this.type,
    required this.title,
    required this.duration,
    required this.fadeInTime,
    required this.fadeOutTime,
    required this.pauseVideo,
    required this.choices,
  });

  final int id;
  final int type;
  final String title;
  final Duration duration;
  final Duration fadeInTime;
  final Duration fadeOutTime;
  final bool pauseVideo;
  final List<InteractiveChoice> choices;

  factory InteractiveQuestion.fromJson(Map<String, dynamic> json) {
    final qid = _asInt(json['id']);
    final rawChoices = json['choices'];
    final choices = <InteractiveChoice>[];
    if (rawChoices is List) {
      for (final raw in rawChoices) {
        if (raw is Map) {
          choices.add(
            InteractiveChoice.fromJson(
              Map<String, dynamic>.from(raw),
              fallbackQuestionId: qid,
            ),
          );
        }
      }
    }
    return InteractiveQuestion(
      id: qid,
      type: _asInt(json['type'], fallback: 1),
      title: json['title']?.toString().trim() ?? '',
      duration: _parseSteinDuration(json['duration']),
      fadeInTime: _parseSteinDuration(json['fade_in_time']),
      fadeOutTime: _parseSteinDuration(json['fade_out_time']),
      pauseVideo: _asInt(json['pause_video']) == 1,
      choices: List.unmodifiable(choices),
    );
  }
}

class InteractiveStoryNode {
  const InteractiveStoryNode({
    required this.nodeId,
    required this.edgeId,
    required this.title,
    required this.cid,
    this.startPosMs = 0,
    this.cover = '',
    this.cursor = 0,
    this.isCurrent = false,
  });

  final int nodeId;
  final int edgeId;
  final String title;
  final int cid;
  final int startPosMs;
  final String cover;
  final int cursor;
  final bool isCurrent;

  factory InteractiveStoryNode.fromJson(Map<String, dynamic> json) =>
      InteractiveStoryNode(
        nodeId: _asInt(json['node_id']),
        edgeId: _asInt(json['edge_id']),
        title: json['title']?.toString().trim() ?? '',
        cid: _asInt(json['cid']),
        startPosMs: _asInt(json['start_pos']),
        cover: normalizeMediaUrl(json['cover']?.toString() ?? ''),
        cursor: _asInt(json['cursor']),
        isCurrent: _asInt(json['is_current']) == 1,
      );
}

class InteractiveHiddenVar {
  const InteractiveHiddenVar({
    required this.id,
    required this.idV2,
    required this.name,
    required this.type,
    required this.value,
    this.isShow = false,
    this.skipOverwrite = false,
  });

  final String id;
  final String idV2;
  final String name;
  final int type;
  final double value;
  final bool isShow;
  final bool skipOverwrite;

  InteractiveHiddenVar copyWith({
    double? value,
    bool? isShow,
    bool? skipOverwrite,
  }) => InteractiveHiddenVar(
    id: id,
    idV2: idV2,
    name: name,
    type: type,
    value: value ?? this.value,
    isShow: isShow ?? this.isShow,
    skipOverwrite: skipOverwrite ?? this.skipOverwrite,
  );

  String get formattedValue {
    final rounded = value.roundToDouble();
    if ((value - rounded).abs() < 1e-9) {
      return rounded.toInt().toString();
    }
    return value.toStringAsFixed(1);
  }

  factory InteractiveHiddenVar.fromJson(Map<String, dynamic> json) =>
      InteractiveHiddenVar(
        id: json['id']?.toString() ?? '',
        idV2: json['id_v2']?.toString() ?? '',
        name: json['name']?.toString().trim() ?? '',
        type: _asInt(json['type'], fallback: 1),
        value: _asDouble(json['value']),
        isShow: _asInt(json['is_show']) == 1,
        skipOverwrite: _asInt(json['skip_overwrite']) == 1,
      );
}

class InteractivePreloadVideo {
  const InteractivePreloadVideo({
    required this.aid,
    required this.cid,
    this.edgeId = 0,
  });

  final int aid;
  final int cid;
  final int edgeId;

  factory InteractivePreloadVideo.fromJson(Map<String, dynamic> json) =>
      InteractivePreloadVideo(
        aid: _asInt(json['aid']),
        cid: _asInt(json['cid']),
        edgeId: _asInt(json['edge_id']),
      );
}

class InteractiveEdgeInfo {
  const InteractiveEdgeInfo({
    required this.title,
    required this.edgeId,
    required this.isLeaf,
    required this.noBacktracking,
    required this.noEvaluation,
    required this.dimension,
    required this.questions,
    required this.storyList,
    required this.hiddenVars,
    required this.preloadVideos,
  });

  final String title;
  final int edgeId;
  final bool isLeaf;
  final bool noBacktracking;
  final bool noEvaluation;
  final Size dimension;
  final List<InteractiveQuestion> questions;
  final List<InteractiveStoryNode> storyList;
  final List<InteractiveHiddenVar> hiddenVars;
  final List<InteractivePreloadVideo> preloadVideos;

  InteractiveStoryNode? get currentStoryNode {
    for (final node in storyList) {
      if (node.isCurrent) return node;
    }
    for (final node in storyList) {
      if (node.edgeId == edgeId) return node;
    }
    return storyList.isEmpty ? null : storyList.last;
  }

  int? resolveCid({int fallbackCid = 0}) {
    final current = currentStoryNode;
    if (current != null && current.cid > 0) return current.cid;
    for (final q in questions) {
      for (final c in q.choices) {
        if (c.cid > 0 && c.edgeId == edgeId) return c.cid;
      }
    }
    return fallbackCid > 0 ? fallbackCid : null;
  }

  factory InteractiveEdgeInfo.fromJson(Map<String, dynamic> json) {
    final edges = _asMap(json['edges']);
    final rawDim = _asMap(edges['dimension']);
    final width = _asDouble(rawDim['width'], fallback: 1920);
    final height = _asDouble(rawDim['height'], fallback: 1080);

    final questions = <InteractiveQuestion>[];
    final rawQuestions = edges['questions'];
    if (rawQuestions is List) {
      for (final raw in rawQuestions) {
        if (raw is Map) {
          questions.add(
            InteractiveQuestion.fromJson(Map<String, dynamic>.from(raw)),
          );
        }
      }
    }

    final storyList = <InteractiveStoryNode>[];
    final rawStory = json['story_list'];
    if (rawStory is List) {
      for (final raw in rawStory) {
        if (raw is Map) {
          storyList.add(
            InteractiveStoryNode.fromJson(Map<String, dynamic>.from(raw)),
          );
        }
      }
    }

    final hiddenVars = <InteractiveHiddenVar>[];
    final rawVars = json['hidden_vars'];
    if (rawVars is List) {
      for (final raw in rawVars) {
        if (raw is Map) {
          hiddenVars.add(
            InteractiveHiddenVar.fromJson(Map<String, dynamic>.from(raw)),
          );
        }
      }
    }

    final preloadVideos = <InteractivePreloadVideo>[];
    final rawPreload = _asMap(json['preload'])['video'];
    if (rawPreload is List) {
      for (final raw in rawPreload) {
        if (raw is Map) {
          final entry = InteractivePreloadVideo.fromJson(
            Map<String, dynamic>.from(raw),
          );
          if (entry.cid > 0) preloadVideos.add(entry);
        }
      }
    }

    return InteractiveEdgeInfo(
      title: json['title']?.toString().trim() ?? '',
      edgeId: _asInt(json['edge_id']),
      isLeaf: _asInt(json['is_leaf']) == 1,
      noBacktracking: _asInt(json['no_backtracking']) == 1,
      noEvaluation: _asInt(json['no_evaluation']) == 1,
      dimension: Size(width > 0 ? width : 1920, height > 0 ? height : 1080),
      questions: List.unmodifiable(questions),
      storyList: List.unmodifiable(storyList),
      hiddenVars: List.unmodifiable(hiddenVars),
      preloadVideos: List.unmodifiable(preloadVideos),
    );
  }
}

Duration _parseSteinDuration(Object? raw) {
  final value = _asInt(raw);
  if (value <= 0) return Duration.zero;
  // Bilibili Stein v2 expresses timings in milliseconds, while some legacy
  // mocks or edges supply small integer seconds.
  if (value < 100) return Duration(seconds: value);
  return Duration(milliseconds: value);
}

Map<String, dynamic> _asMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const <String, dynamic>{};

int _asInt(Object? value, {int fallback = 0}) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v) ?? fallback,
  _ => fallback,
};

double _asDouble(Object? value, {double fallback = 0}) => switch (value) {
  num v => v.toDouble(),
  String v => double.tryParse(v) ?? fallback,
  _ => fallback,
};

double? _asNullableDouble(Object? value) => switch (value) {
  num v => v.toDouble(),
  String v => double.tryParse(v),
  _ => null,
};
