import Foundation
import MediaPlayer
import UIKit
import Combine

/// 音乐控制。
///
/// iOS 限制说明（如实实现能做的部分）：
/// - MPMusicPlayerController.systemMusicPlayer 控制的是系统音乐队列（Apple Music / 本地媒体库），
///   播放/暂停/上下首、曲名歌手封面都能拿到。
/// - 网易云、QQ 音乐等第三方 App 没有公开 API 让别的 App 控制它或读取它的正在播放信息；
///   MPRemoteCommandCenter 是「接收」系统遥控指令的，不是「发送」给别人的。
///   所以第三方 App 在后台播放时，本 App 拿不到曲目信息，也控制不了——
///   界面会提示用户打开音乐 App 播放。想在骑行桌面里控歌，用 Apple Music 或本地音乐最完整。
final class MusicManager: ObservableObject {
    @Published private(set) var title: String?
    @Published private(set) var artist: String?
    @Published private(set) var artwork: UIImage?
    @Published private(set) var isPlaying: Bool = false

    private let player = MPMusicPlayerController.systemMusicPlayer
    private var observers: [NSObjectProtocol] = []

    var hasItem: Bool { title != nil }

    func start() {
        MPMediaLibrary.requestAuthorization { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        player.beginGeneratingPlaybackNotifications()
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .MPMusicPlayerControllerNowPlayingItemDidChange,
            object: player, queue: .main) { [weak self] _ in self?.refresh() })
        observers.append(center.addObserver(
            forName: .MPMusicPlayerControllerPlaybackStateDidChange,
            object: player, queue: .main) { [weak self] _ in self?.refresh() })
        refresh()
    }

    func refresh() {
        let item = player.nowPlayingItem
        title = item?.title
        artist = item?.artist
        artwork = item?.artwork?.image(at: CGSize(width: 200, height: 200))
        isPlaying = player.playbackState == .playing
    }

    func togglePlayPause() {
        if player.playbackState == .playing {
            player.pause()
        } else {
            player.play()
        }
        // 状态通知会刷新界面，这里先乐观更新避免按钮迟滞。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refresh() }
    }

    func next() {
        player.skipToNextItem()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refresh() }
    }

    func previous() {
        // 播放超过 3 秒先回到本曲开头，符合主流播放器习惯。
        if player.currentPlaybackTime > 3 {
            player.skipToBeginning()
        } else {
            player.skipToPreviousItem()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refresh() }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        player.endGeneratingPlaybackNotifications()
    }
}
