/// Stable watched-episode keys for Bilibili UGC multi-page videos.
String ugcMediaWatchKey(String bvid) => 'ugc:$bvid';

String ugcPageWatchKey(String bvid, int cid) => 'ugc:$bvid:$cid';
