import 'package:simple_live_tv_app/app/utils.dart';

class AccountSyncGuard {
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
