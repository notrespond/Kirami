import 'subtitle_translator.dart';

/// Internal (non-UI) subtitle glossary and conservative ASR homophone fixes.
///
/// Entries are matched selectively against the current sentence, media title,
/// and recent context so unrelated videos incur zero extra prompt tokens.
class BuiltinGlossaryEntry {
  const BuiltinGlossaryEntry(
    this.term,
    this.target, {
    this.asciiBoundary = false,
  });

  final String term;
  final String target;
  final bool asciiBoundary;
}

const List<BuiltinGlossaryEntry> kBuiltinGlossaryEntries = [
  // CS2 / tactical FPS (maps & unambiguous esports terms)
  BuiltinGlossaryEntry('Mirage', '荒漠迷城', asciiBoundary: true),
  BuiltinGlossaryEntry('Inferno', '炼狱小镇', asciiBoundary: true),
  BuiltinGlossaryEntry('Dust2', '炙热沙城2', asciiBoundary: true),
  BuiltinGlossaryEntry('Dust 2', '炙热沙城2', asciiBoundary: true),
  BuiltinGlossaryEntry('Nuke', '核子危机', asciiBoundary: true),
  BuiltinGlossaryEntry('Ancient', '远古遗迹', asciiBoundary: true),
  BuiltinGlossaryEntry('Anubis', '阿努比斯', asciiBoundary: true),
  BuiltinGlossaryEntry('Vertigo', '殒命大厦', asciiBoundary: true),
  BuiltinGlossaryEntry('Overpass', '死亡游乐园', asciiBoundary: true),
  BuiltinGlossaryEntry('eco round', '经济局', asciiBoundary: true),
  BuiltinGlossaryEntry('force buy', '强起', asciiBoundary: true),
  BuiltinGlossaryEntry('full buy', '全起', asciiBoundary: true),
  BuiltinGlossaryEntry('half buy', '半起', asciiBoundary: true),
  BuiltinGlossaryEntry('rush B', '冲B', asciiBoundary: true),
  BuiltinGlossaryEntry('rush A', '冲A', asciiBoundary: true),
  BuiltinGlossaryEntry('entry frag', '突破击杀', asciiBoundary: true),
  BuiltinGlossaryEntry("peeker's advantage", '拉枪优势', asciiBoundary: true),
  BuiltinGlossaryEntry('jiggle peek', '晃身探点', asciiBoundary: true),
  BuiltinGlossaryEntry('off-angle', '非常规架点', asciiBoundary: true),
  BuiltinGlossaryEntry('spray pattern', '弹道散布', asciiBoundary: true),
  BuiltinGlossaryEntry('defuse kit', '拆弹器', asciiBoundary: true),
  BuiltinGlossaryEntry('bomb plant', '下包', asciiBoundary: true),
  BuiltinGlossaryEntry('T side', 'T方', asciiBoundary: true),
  BuiltinGlossaryEntry('CT side', 'CT方', asciiBoundary: true),
  BuiltinGlossaryEntry('headshot', '爆头', asciiBoundary: true),
  BuiltinGlossaryEntry('wallbang', '穿墙击杀', asciiBoundary: true),
  BuiltinGlossaryEntry('prefire', '提前枪', asciiBoundary: true),
  BuiltinGlossaryEntry('one-tap', '一枪爆头', asciiBoundary: true),
  BuiltinGlossaryEntry('crosshair', '准星', asciiBoundary: true),
  BuiltinGlossaryEntry('recoil', '后坐力', asciiBoundary: true),
  BuiltinGlossaryEntry('retake', '回防', asciiBoundary: true),
  BuiltinGlossaryEntry('clutch', '残局', asciiBoundary: true),
  BuiltinGlossaryEntry('molotov', '燃烧弹', asciiBoundary: true),
  BuiltinGlossaryEntry('molly', '燃烧弹', asciiBoundary: true),
  BuiltinGlossaryEntry('lurker', '自由人', asciiBoundary: true),
  BuiltinGlossaryEntry('IGL', '指挥', asciiBoundary: true),
  BuiltinGlossaryEntry('AWP', 'AWP', asciiBoundary: true),
  BuiltinGlossaryEntry('Vandal', '狂徒', asciiBoundary: true),
  // General gaming / MOBA / RPG / Souls / indie
  BuiltinGlossaryEntry('patch notes', '更新日志', asciiBoundary: true),
  BuiltinGlossaryEntry('boss rush', 'Boss连战', asciiBoundary: true),
  BuiltinGlossaryEntry('crit rate', '暴击率', asciiBoundary: true),
  BuiltinGlossaryEntry('crit damage', '暴击伤害', asciiBoundary: true),
  BuiltinGlossaryEntry('drop rate', '掉率', asciiBoundary: true),
  BuiltinGlossaryEntry('hotfix', '热修复', asciiBoundary: true),
  BuiltinGlossaryEntry('rework', '重做', asciiBoundary: true),
  BuiltinGlossaryEntry('nerf', '削弱', asciiBoundary: true),
  BuiltinGlossaryEntry('buff', '加强', asciiBoundary: true),
  BuiltinGlossaryEntry('hitbox', '判定框', asciiBoundary: true),
  BuiltinGlossaryEntry('hurtbox', '受击框', asciiBoundary: true),
  BuiltinGlossaryEntry('i-frame', '无敌帧', asciiBoundary: true),
  BuiltinGlossaryEntry('parry', '弹反', asciiBoundary: true),
  BuiltinGlossaryEntry('riposte', '处决反击', asciiBoundary: true),
  BuiltinGlossaryEntry('stagger', '失衡硬直', asciiBoundary: true),
  BuiltinGlossaryEntry('speedrun', '速通', asciiBoundary: true),
  BuiltinGlossaryEntry('no-hit', '无伤', asciiBoundary: true),
  BuiltinGlossaryEntry('permadeath', '永久死亡', asciiBoundary: true),
  BuiltinGlossaryEntry('roguelike', '肉鸽', asciiBoundary: true),
  BuiltinGlossaryEntry('roguelite', '轻肉鸽', asciiBoundary: true),
  BuiltinGlossaryEntry('metroidvania', '类银河恶魔城', asciiBoundary: true),
  BuiltinGlossaryEntry('soulslike', '类魂', asciiBoundary: true),
  BuiltinGlossaryEntry('endgame', '终局玩法', asciiBoundary: true),
  BuiltinGlossaryEntry('cooldown', '冷却时间', asciiBoundary: true),
  BuiltinGlossaryEntry('respawn', '重生', asciiBoundary: true),
  BuiltinGlossaryEntry('gank', '抓人', asciiBoundary: true),
  BuiltinGlossaryEntry('smurf', '炸鱼小号', asciiBoundary: true),
  BuiltinGlossaryEntry('AFK', '挂机', asciiBoundary: true),
  BuiltinGlossaryEntry('DPS', '秒伤', asciiBoundary: true),
  BuiltinGlossaryEntry('AoE', '范围伤害', asciiBoundary: true),
  BuiltinGlossaryEntry('PVE', 'PVE', asciiBoundary: true),
  BuiltinGlossaryEntry('PVP', 'PVP', asciiBoundary: true),
  BuiltinGlossaryEntry('MMR', '隐藏分', asciiBoundary: true),
  BuiltinGlossaryEntry('RNG', '随机概率', asciiBoundary: true),
  BuiltinGlossaryEntry('NG+', '多周目', asciiBoundary: true),
  BuiltinGlossaryEntry('DLC', 'DLC', asciiBoundary: true),
  BuiltinGlossaryEntry('GOTY', '年度最佳', asciiBoundary: true),
  BuiltinGlossaryEntry('MVP', 'MVP', asciiBoundary: true),
  BuiltinGlossaryEntry('gg', 'GG', asciiBoundary: true),
  BuiltinGlossaryEntry('glhf', '祝双方好运', asciiBoundary: true),
  // ACG: Anime / Manga / Light Novel / Galgame / Vocaloid / Goods / VTuber
  BuiltinGlossaryEntry('スパチャ', 'SC'),
  BuiltinGlossaryEntry('スーパーチャット', 'SC'),
  BuiltinGlossaryEntry('アーカイブ', '回放'),
  BuiltinGlossaryEntry('切り抜き', '切片'),
  BuiltinGlossaryEntry('同時視聴', '同步视听'),
  BuiltinGlossaryEntry('初配信', '初播'),
  BuiltinGlossaryEntry('歌枠', '歌回'),
  BuiltinGlossaryEntry('雑談', '杂谈'),
  BuiltinGlossaryEntry('メン限', '会限'),
  BuiltinGlossaryEntry('メンバーシップ', '会员'),
  BuiltinGlossaryEntry('凸待ち', '连麦待机'),
  BuiltinGlossaryEntry('箱推し', '团推'),
  BuiltinGlossaryEntry('単推し', '单推'),
  BuiltinGlossaryEntry('てぇてぇ', '贴贴'),
  BuiltinGlossaryEntry('草生える', '笑死'),
  BuiltinGlossaryEntry('初見', '初见'),
  BuiltinGlossaryEntry('配信', '直播'),
  BuiltinGlossaryEntry('推し', '推'),
  BuiltinGlossaryEntry('神回', '神回'),
  BuiltinGlossaryEntry('神作画', '神作画'),
  BuiltinGlossaryEntry('作画崩壊', '作画崩坏'),
  BuiltinGlossaryEntry('聖地巡礼', '圣地巡礼'),
  BuiltinGlossaryEntry('絵コンテ', '分镜'),
  BuiltinGlossaryEntry('アフレコ', '配音'),
  BuiltinGlossaryEntry('総集編', '总集篇'),
  BuiltinGlossaryEntry('劇場版', '剧场版'),
  BuiltinGlossaryEntry('先行上映', '先行上映'),
  BuiltinGlossaryEntry('最終回', '最终回'),
  BuiltinGlossaryEntry('続編', '续作'),
  BuiltinGlossaryEntry('リメイク', '重制'),
  BuiltinGlossaryEntry('スピンオフ', '外传'),
  BuiltinGlossaryEntry('異世界', '异世界'),
  BuiltinGlossaryEntry('転生', '转生'),
  BuiltinGlossaryEntry('ハーレム', '后宫'),
  BuiltinGlossaryEntry('ツンデレ', '傲娇'),
  BuiltinGlossaryEntry('ヤンデレ', '病娇'),
  BuiltinGlossaryEntry('クーデレ', '三无'),
  BuiltinGlossaryEntry('幼馴染', '青梅竹马'),
  BuiltinGlossaryEntry('同人誌', '同人志'),
  BuiltinGlossaryEntry('コミケ', 'Comiket'),
  BuiltinGlossaryEntry('コスプレ', 'Cosplay'),
  BuiltinGlossaryEntry('フィギュア', '手办'),
  BuiltinGlossaryEntry('ねんどろいど', '粘土人'),
  BuiltinGlossaryEntry('ガンプラ', '高达模型'),
  BuiltinGlossaryEntry('一番くじ', '一番赏'),
  BuiltinGlossaryEntry('缶バッジ', '吧唧'),
  BuiltinGlossaryEntry('アクスタ', '立牌'),
  BuiltinGlossaryEntry('抱き枕', '抱枕'),
  BuiltinGlossaryEntry('ボカロ', 'Vocaloid'),
  BuiltinGlossaryEntry('歌ってみた', '翻唱'),
  BuiltinGlossaryEntry('踊ってみた', '翻跳'),
  BuiltinGlossaryEntry('弾いてみた', '演奏'),
  BuiltinGlossaryEntry('ラノベ', '轻小说'),
  BuiltinGlossaryEntry('ノベルゲーム', '视觉小说'),
  BuiltinGlossaryEntry('ギャルゲー', 'Galgame'),
  BuiltinGlossaryEntry('ソシャゲ', '手游'),
  BuiltinGlossaryEntry('リセマラ', '刷初始'),
  BuiltinGlossaryEntry('すり抜け', '歪了'),
  BuiltinGlossaryEntry('ピックアップ', 'UP池'),
  BuiltinGlossaryEntry('ガチャ', '抽卡'),
  BuiltinGlossaryEntry('天井', '保底'),
  BuiltinGlossaryEntry('完凸', '满破'),
  BuiltinGlossaryEntry('無課金', '零氪'),
  BuiltinGlossaryEntry('微課金', '微氪'),
  BuiltinGlossaryEntry('廃課金', '重氪'),
  BuiltinGlossaryEntry('周回', '刷本'),
  BuiltinGlossaryEntry('コラボ', '联动'),
  BuiltinGlossaryEntry('復刻', '复刻'),
  BuiltinGlossaryEntry('ネタバレ', '剧透'),
  BuiltinGlossaryEntry('死亡フラグ', '死亡Flag'),
  BuiltinGlossaryEntry('中二病', '中二病'),
  BuiltinGlossaryEntry('社畜', '社畜'),
  BuiltinGlossaryEntry('リア充', '现充'),
  BuiltinGlossaryEntry('アニソン', '动画歌曲'),
  BuiltinGlossaryEntry('キャラソン', '角色歌'),
  BuiltinGlossaryEntry('声優', '声优'),
  BuiltinGlossaryEntry('円盤', 'BD光盘'),
  BuiltinGlossaryEntry('TVアニメ', 'TV动画'),
  BuiltinGlossaryEntry('オタク', '阿宅'),
  BuiltinGlossaryEntry('slice of life', '日常系', asciiBoundary: true),
  BuiltinGlossaryEntry('filler episode', '原创水集', asciiBoundary: true),
  BuiltinGlossaryEntry('light novel', '轻小说', asciiBoundary: true),
  BuiltinGlossaryEntry('visual novel', '视觉小说', asciiBoundary: true),
  BuiltinGlossaryEntry('key visual', '主视觉图', asciiBoundary: true),
  BuiltinGlossaryEntry('storyboard', '分镜', asciiBoundary: true),
  BuiltinGlossaryEntry('VTuber', 'VTuber', asciiBoundary: true),
  BuiltinGlossaryEntry('Vocaloid', 'Vocaloid', asciiBoundary: true),
  BuiltinGlossaryEntry('seiyuu', '声优', asciiBoundary: true),
  BuiltinGlossaryEntry('isekai', '异世界', asciiBoundary: true),
  BuiltinGlossaryEntry('tsundere', '傲娇', asciiBoundary: true),
  BuiltinGlossaryEntry('yandere', '病娇', asciiBoundary: true),
  BuiltinGlossaryEntry('kuudere', '三无', asciiBoundary: true),
  BuiltinGlossaryEntry('senpai', '前辈', asciiBoundary: true),
  BuiltinGlossaryEntry('kouhai', '后辈', asciiBoundary: true),
  BuiltinGlossaryEntry('cosplay', 'Cosplay', asciiBoundary: true),
  BuiltinGlossaryEntry('doujinshi', '同人志', asciiBoundary: true),
  BuiltinGlossaryEntry('doujin', '同人', asciiBoundary: true),
  BuiltinGlossaryEntry('sakuga', '作画', asciiBoundary: true),
  BuiltinGlossaryEntry('mecha', '机甲', asciiBoundary: true),
  BuiltinGlossaryEntry('shonen', '少年漫', asciiBoundary: true),
  BuiltinGlossaryEntry('shounen', '少年漫', asciiBoundary: true),
  BuiltinGlossaryEntry('shojo', '少女漫', asciiBoundary: true),
  BuiltinGlossaryEntry('shoujo', '少女漫', asciiBoundary: true),
  BuiltinGlossaryEntry('seinen', '青年漫', asciiBoundary: true),
  BuiltinGlossaryEntry('manga', '漫画', asciiBoundary: true),
  BuiltinGlossaryEntry('manhwa', '韩漫', asciiBoundary: true),
  BuiltinGlossaryEntry('manhua', '国漫', asciiBoundary: true),
  BuiltinGlossaryEntry('gacha', '抽卡', asciiBoundary: true),
  BuiltinGlossaryEntry('Nendoroid', '粘土人', asciiBoundary: true),
  BuiltinGlossaryEntry('Gunpla', '高达模型', asciiBoundary: true),
  BuiltinGlossaryEntry('Comiket', 'Comiket', asciiBoundary: true),
  BuiltinGlossaryEntry('OVA', 'OVA', asciiBoundary: true),
  BuiltinGlossaryEntry('OAD', 'OAD', asciiBoundary: true),
  BuiltinGlossaryEntry('ONA', 'ONA', asciiBoundary: true),
  BuiltinGlossaryEntry('OST', '原声带', asciiBoundary: true),
  BuiltinGlossaryEntry('BGM', '背景音乐', asciiBoundary: true),
  BuiltinGlossaryEntry('AMV', 'AMV', asciiBoundary: true),
  BuiltinGlossaryEntry('MAD', 'MAD', asciiBoundary: true),
  // Tech / AI / Software Dev / Hardware / Rendering / Kirami
  BuiltinGlossaryEntry('pull request', 'PR', asciiBoundary: true),
  BuiltinGlossaryEntry('merge request', 'MR', asciiBoundary: true),
  BuiltinGlossaryEntry('ray tracing', '光线追踪', asciiBoundary: true),
  BuiltinGlossaryEntry('path tracing', '路径追踪', asciiBoundary: true),
  BuiltinGlossaryEntry('thermal throttling', '过热降频', asciiBoundary: true),
  BuiltinGlossaryEntry('screen tearing', '画面撕裂', asciiBoundary: true),
  BuiltinGlossaryEntry('microstutter', '微卡顿', asciiBoundary: true),
  BuiltinGlossaryEntry('frame pacing', '帧时间稳定性', asciiBoundary: true),
  BuiltinGlossaryEntry('frame drop', '掉帧', asciiBoundary: true),
  BuiltinGlossaryEntry('frame rate', '帧率', asciiBoundary: true),
  BuiltinGlossaryEntry('context window', '上下文窗口', asciiBoundary: true),
  BuiltinGlossaryEntry('fine-tuning', '微调', asciiBoundary: true),
  BuiltinGlossaryEntry('quantization', '量化', asciiBoundary: true),
  BuiltinGlossaryEntry('upscaling', '超分辨率', asciiBoundary: true),
  BuiltinGlossaryEntry('benchmark', '跑分测试', asciiBoundary: true),
  BuiltinGlossaryEntry('overclock', '超频', asciiBoundary: true),
  BuiltinGlossaryEntry('undervolt', '降压超频', asciiBoundary: true),
  BuiltinGlossaryEntry('bottleneck', '瓶颈', asciiBoundary: true),
  BuiltinGlossaryEntry('latency', '延迟', asciiBoundary: true),
  BuiltinGlossaryEntry('throughput', '吞吐量', asciiBoundary: true),
  BuiltinGlossaryEntry('tokenizer', '分词器', asciiBoundary: true),
  BuiltinGlossaryEntry('Transformer', 'Transformer', asciiBoundary: true),
  BuiltinGlossaryEntry('TensorRT', 'TensorRT', asciiBoundary: true),
  BuiltinGlossaryEntry('PyTorch', 'PyTorch', asciiBoundary: true),
  BuiltinGlossaryEntry('DirectML', 'DirectML', asciiBoundary: true),
  BuiltinGlossaryEntry('DirectX', 'DirectX', asciiBoundary: true),
  BuiltinGlossaryEntry('OpenGL', 'OpenGL', asciiBoundary: true),
  BuiltinGlossaryEntry('WebGPU', 'WebGPU', asciiBoundary: true),
  BuiltinGlossaryEntry('WebSocket', 'WebSocket', asciiBoundary: true),
  BuiltinGlossaryEntry('FFmpeg', 'FFmpeg', asciiBoundary: true),
  BuiltinGlossaryEntry('Docker', 'Docker', asciiBoundary: true),
  BuiltinGlossaryEntry('Kubernetes', 'Kubernetes', asciiBoundary: true),
  BuiltinGlossaryEntry('TypeScript', 'TypeScript', asciiBoundary: true),
  BuiltinGlossaryEntry('JavaScript', 'JavaScript', asciiBoundary: true),
  BuiltinGlossaryEntry('Python', 'Python', asciiBoundary: true),
  BuiltinGlossaryEntry('Kotlin', 'Kotlin', asciiBoundary: true),
  BuiltinGlossaryEntry('Linux', 'Linux', asciiBoundary: true),
  BuiltinGlossaryEntry('GitHub', 'GitHub', asciiBoundary: true),
  BuiltinGlossaryEntry('GitLab', 'GitLab', asciiBoundary: true),
  BuiltinGlossaryEntry('Kirami', 'Kirami', asciiBoundary: true),
  BuiltinGlossaryEntry('BiliPure', 'BiliPure', asciiBoundary: true),
  BuiltinGlossaryEntry('Flutter', 'Flutter', asciiBoundary: true),
  BuiltinGlossaryEntry('Vulkan', 'Vulkan', asciiBoundary: true),
  BuiltinGlossaryEntry('CUDA', 'CUDA', asciiBoundary: true),
  BuiltinGlossaryEntry('ONNX', 'ONNX', asciiBoundary: true),
  BuiltinGlossaryEntry('GGUF', 'GGUF', asciiBoundary: true),
  BuiltinGlossaryEntry('LoRA', 'LoRA', asciiBoundary: true),
  BuiltinGlossaryEntry('RAG', 'RAG', asciiBoundary: true),
  BuiltinGlossaryEntry('MCP', 'MCP', asciiBoundary: true),
  BuiltinGlossaryEntry('LLM', '大模型', asciiBoundary: true),
  BuiltinGlossaryEntry('ASR', '语音识别', asciiBoundary: true),
  BuiltinGlossaryEntry('STT', '语音转文字', asciiBoundary: true),
  BuiltinGlossaryEntry('TTS', '语音合成', asciiBoundary: true),
  BuiltinGlossaryEntry('VAD', '人声检测', asciiBoundary: true),
  BuiltinGlossaryEntry('VRAM', '显存', asciiBoundary: true),
  BuiltinGlossaryEntry('GPU', '显卡', asciiBoundary: true),
  BuiltinGlossaryEntry('CPU', '处理器', asciiBoundary: true),
  BuiltinGlossaryEntry('NPU', 'NPU', asciiBoundary: true),
  BuiltinGlossaryEntry('SSD', '固态硬盘', asciiBoundary: true),
  BuiltinGlossaryEntry('NVMe', 'NVMe', asciiBoundary: true),
  BuiltinGlossaryEntry('DDR5', 'DDR5', asciiBoundary: true),
  BuiltinGlossaryEntry('OLED', 'OLED', asciiBoundary: true),
  BuiltinGlossaryEntry('HDR', 'HDR', asciiBoundary: true),
  BuiltinGlossaryEntry('VRR', '可变刷新率', asciiBoundary: true),
  BuiltinGlossaryEntry('V-Sync', '垂直同步', asciiBoundary: true),
  BuiltinGlossaryEntry('G-Sync', 'G-Sync', asciiBoundary: true),
  BuiltinGlossaryEntry('FreeSync', 'FreeSync', asciiBoundary: true),
  BuiltinGlossaryEntry('DLSS', 'DLSS', asciiBoundary: true),
  BuiltinGlossaryEntry('FSR', 'FSR', asciiBoundary: true),
  BuiltinGlossaryEntry('XeSS', 'XeSS', asciiBoundary: true),
  BuiltinGlossaryEntry('FPS', '帧率', asciiBoundary: true),
  BuiltinGlossaryEntry('API', 'API', asciiBoundary: true),
  BuiltinGlossaryEntry('SDK', 'SDK', asciiBoundary: true),
  BuiltinGlossaryEntry('CLI', '命令行', asciiBoundary: true),
  BuiltinGlossaryEntry('GUI', '图形界面', asciiBoundary: true),
  BuiltinGlossaryEntry('IDE', 'IDE', asciiBoundary: true),
  BuiltinGlossaryEntry('CI/CD', 'CI/CD', asciiBoundary: true),
  BuiltinGlossaryEntry('DPAPI', 'DPAPI', asciiBoundary: true),
  BuiltinGlossaryEntry('OAuth', 'OAuth', asciiBoundary: true),
  BuiltinGlossaryEntry('gRPC', 'gRPC', asciiBoundary: true),
  BuiltinGlossaryEntry('JSON', 'JSON', asciiBoundary: true),
  BuiltinGlossaryEntry('YAML', 'YAML', asciiBoundary: true),
  BuiltinGlossaryEntry('HTTPS', 'HTTPS', asciiBoundary: true),
  BuiltinGlossaryEntry('TLS', 'TLS', asciiBoundary: true),
  BuiltinGlossaryEntry('DNS', 'DNS', asciiBoundary: true),
];

final List<(BuiltinGlossaryEntry entry, RegExp? pattern)> _compiledGlossary = [
  for (final entry in kBuiltinGlossaryEntries)
    (
      entry,
      entry.asciiBoundary
          ? RegExp(
              '(?<![A-Za-z0-9])${RegExp.escape(entry.term)}(?![A-Za-z0-9])',
              caseSensitive: false,
            )
          : null,
    ),
];

final List<(RegExp pattern, String replacement)> _asrHomophoneFixes = [
  (RegExp(r'(打|开|玩)一\s*[qQ]\s*局'), r'$1一局'),
  (RegExp(r'([打玩开])一\s*Q\s*([，,。、\s]|$)'), r'$1一局$2'),
  (RegExp(r'(?<![A-Za-z])[cC]\s+[tT](?=\s*(?:检查|点位|方|side))'), 'CT'),
];

/// Applies conservative fixes for unambiguous SenseVoice homophone glitches
/// before sending text to the translation API.
String normalizeBuiltinAsrHomophones(String text) {
  var value = text;
  for (final (pattern, replacement) in _asrHomophoneFixes) {
    value = value.replaceAllMapped(pattern, (match) {
      var out = replacement;
      for (var i = match.groupCount; i >= 1; i--) {
        out = out.replaceAll('\$$i', match.group(i) ?? '');
      }
      return out;
    });
  }
  return value;
}

/// Returns up to [maxHints] built-in glossary entries whose source term
/// appears in the current utterance, video/room title, or recent context.
List<BuiltinGlossaryEntry> matchBuiltinGlossaryHints({
  required String text,
  SubtitleTranslationContext? context,
  int maxHints = 10,
}) {
  if (maxHints <= 0) return const [];
  final buffer = StringBuffer(text);
  if (context != null) {
    if (context.mediaTitle.isNotEmpty) {
      buffer.write(' ');
      buffer.write(context.mediaTitle);
    }
    for (final pair in context.recentPairs) {
      if (pair.source.isNotEmpty) {
        buffer.write(' ');
        buffer.write(pair.source);
      }
    }
  }
  final haystack = buffer.toString();
  if (haystack.trim().isEmpty) return const [];
  final matches = <BuiltinGlossaryEntry>[];
  for (final (entry, pattern) in _compiledGlossary) {
    final hit = pattern != null
        ? pattern.hasMatch(haystack)
        : haystack.contains(entry.term);
    if (!hit) continue;
    matches.add(entry);
    if (matches.length >= maxHints) break;
  }
  return matches;
}

/// Formats matched built-in glossary hints for system prompt injection.
/// Returns `''` when no glossary term is relevant (zero extra prompt tokens).
String formatBuiltinGlossaryHint({
  required String text,
  SubtitleTranslationContext? context,
  int maxHints = 10,
}) {
  final hits = matchBuiltinGlossaryHints(
    text: text,
    context: context,
    maxHints: maxHints,
  );
  if (hits.isEmpty) return '';
  final pairs = hits.map((e) => '${e.term}=${e.target}').join('，');
  return ' 术语参考：$pairs。';
}
