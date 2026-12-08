import 'package:flutter_riverpod/flutter_riverpod.dart';

class MiniPipState {
  const MiniPipState({this.bvid, this.title = ''});

  final String? bvid;
  final String title;

  bool get visible => bvid != null;
}

final miniPipProvider = NotifierProvider<MiniPipController, MiniPipState>(
  MiniPipController.new,
);

class MiniPipController extends Notifier<MiniPipState> {
  @override
  MiniPipState build() => const MiniPipState();

  void open({required String bvid, required String title}) {
    state = MiniPipState(bvid: bvid, title: title);
  }

  void close() => state = const MiniPipState();
}
