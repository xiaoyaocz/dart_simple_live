import 'package:simple_live_app/app/utils.dart';

class AccountSyncGuard {
  static Future<bool> confirmSend(
    String platform, {
    String channel = "局域网",
  }) {
    return Utils.showAlertDialog(
      "即将通过$channel发送 $platform 的登录 Cookie。\n\n"
      "登录凭据等同于账号登录态，请只发送给自己信任的设备；"
      "公共 Wi-Fi、陌生设备和截图分享都可能导致账号被盗。",
      title: "发送账号凭据",
      confirm: "继续发送",
      cancel: "取消",
    );
  }

  static Future<bool> confirmReceive(
    String platform, {
    String source = "局域网设备",
  }) {
    return Utils.showAlertDialog(
      "$source 请求向本机写入 $platform 登录 Cookie。\n\n"
      "只有你本人正在主动同步时才建议接受；拒绝后不会修改当前账号。",
      title: "接收账号凭据",
      confirm: "写入账号",
      cancel: "拒绝",
    );
  }
}
