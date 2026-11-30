Set-Location D:\.dsh-wd\locsim-tweak

git add -A | Out-Null

$msg = @"
fix: 切换位置后同步原 App 的状态标记，左上角图标会亮 (v2.2)

现象：用插件切位置后，地图上蓝点确实动了，
但原 App 左上角那个「正在模拟」图标不亮，分不清到底有没有生效。

原因是原 App 用一个 UserDefaults 键记状态：
  USERDEFAULT_APP_LS_STATE_ISON = "1"

探针日志里能看到这个键。它的界面读这个值决定图标亮不亮。
我直接调 GPSManager 时没动它，所以状态是「没开」。

改法：
- applyLatitude 成功后把该键置 1 并 synchronize
- 再给 AppDelegate 发 receivedLSStateChangedNoti: 让它刷新
- 兜底广播 LSStateChanged 通知
- stop 时置回 0
- 自己维护 isSimulating，供界面显示
"@

git -c user.name="Emoxuan" -c user.email="122203132+emoxuan@users.noreply.github.com" commit -m $msg | Select-Object -Last 2
git push origin main 2>&1 | Select-Object -Last 2
