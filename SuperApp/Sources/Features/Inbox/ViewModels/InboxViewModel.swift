//
//  InboxViewModel.swift
//  SuperApp
//
//  Created on 2026-05-07.
//  Copyright © 2025年 WebBridgeKit. All rights reserved.
//

import Foundation
import RxCocoa
import RxSwift
import UserNotifications
import WebBridgeKit

class InboxViewModel: ViewModel {

    struct Input {
        let refresh: Driver<Void>
        let searchTextChanged: Driver<String>
        let filterSelected: Driver<FilterType>
        let itemSelect: Driver<IndexPath>
        let deleteItem: Driver<IndexPath>
        let markAllRead: Driver<Void>
        let clearAllMessages: Driver<Void>
        let sendTestNotification: Driver<Void>
    }

    struct Output {
        let messageGroups: Driver<[MessageGroup]>
        let isEmpty: Driver<Bool>
        let selectedMessage: Driver<StoredMessage>
        let unreadCount: Driver<Int>
        let reloadData: Driver<Void>
    }

    enum FilterType: Int {
        case all = 0
        case unread
        case apps
        case actionRequired
    }

    enum DisplayMode: Int {
        case latest = 0
        case groups
    }

    struct MessageGroup: InboxDeletionGroup {
        let identifier: String
        let name: String
        var messages: [StoredMessage]
        var messageIDs: [String] { messages.map(\.id) }
        var isExpanded: Bool = true

        init(identifier: String? = nil, name: String, messages: [StoredMessage], isExpanded: Bool = true) {
            self.identifier = identifier ?? name
            self.name = name
            self.messages = messages
            self.isExpanded = isExpanded
        }

        var mostRecentDate: Date {
            messages.map(\.receivedAt).max() ?? .distantPast
        }

        var unreadCount: Int {
            messages.filter { !$0.isRead }.count
        }
    }

    private let messagesRelay = BehaviorRelay<[StoredMessage]>(value: [])
    private let messageGroupsRelay = BehaviorRelay<[MessageGroup]>(value: [])
    private let isEmptyRelay = BehaviorRelay<Bool>(value: true)
    private let selectedMessageRelay = PublishRelay<StoredMessage>()
    private let unreadCountRelay = BehaviorRelay<Int>(value: 0)
    private let reloadDataRelay = PublishRelay<Void>()

    private var searchText: String = ""
    private var currentFilter: FilterType = .all
    private var currentDisplayMode: DisplayMode = .latest
    private var searchDebounceWorkItem: DispatchWorkItem?
    private let pinnedGroupsKey = "inbox.pinnedGroups"
    private let pinnedMessagesKey = "inbox.pinnedMessages"

    override init() {
        // Test-fixture hygiene: pin state persists across launches, which
        // would leak ordering between UI test runs.
        if ProcessInfo.processInfo.isWebBridgeKitUITesting {
            UserDefaults.standard.removeObject(forKey: "inbox.pinnedGroups")
            UserDefaults.standard.removeObject(forKey: "inbox.pinnedMessages")
        }

        super.init()

        // The inbox is channel-scoped; a channel switch on the home screen
        // must re-scope the visible list and the unread count immediately,
        // not on the next engine mutation.
        NotificationCenter.default.rx.notification(DrelPushChannelStore.didChangeNotification)
            .subscribe(onNext: { [weak self] _ in
                self?.applyFilters()
                self?.reloadDataRelay.accept(())
            })
            .disposed(by: rx)
    }

    func deletionForGroup(id: String) -> InboxGroupDeletion? {
        InboxGroupDeletion(groupID: id, channelID: DrelPushChannelStore.shared.inboxChannelID, groups: messageGroupsRelay.value)
    }

    private var pinnedGroupIdentifiers: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: pinnedGroupsKey) ?? [])
    }

    func isGroupPinned(_ index: Int) -> Bool {
        guard index < messageGroupsRelay.value.count else { return false }
        return pinnedGroupIdentifiers.contains(messageGroupsRelay.value[index].identifier)
    }

    /// Pins the group to the top (persisted by group identifier, so it
    /// survives reloads and app restarts), or unpins it.
    func togglePinGroup(_ index: Int) {
        guard index < messageGroupsRelay.value.count else { return }
        let identifier = messageGroupsRelay.value[index].identifier
        var pinned = pinnedGroupIdentifiers
        if pinned.contains(identifier) {
            pinned.remove(identifier)
        } else {
            pinned.insert(identifier)
        }
        UserDefaults.standard.set(Array(pinned), forKey: pinnedGroupsKey)
        applyFilters()
        reloadDataRelay.accept(())
    }

    func deleteGroup(_ deletion: InboxGroupDeletion) {
        let identifiers = deletion.confirmedIDs(channelID: DrelPushChannelStore.shared.inboxChannelID, groups: messageGroupsRelay.value)
        guard !identifiers.isEmpty else { return }
        Task { [weak self] in
            for identifier in identifiers {
                await MessageEngine.shared.deleteMessage(id: identifier)
            }
            self?.loadMessages()
        }
    }

    private var pinnedMessageIdentifiers: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: pinnedMessagesKey) ?? [])
    }

    func isMessagePinned(at indexPath: IndexPath) -> Bool {
        guard indexPath.section < messageGroupsRelay.value.count else { return false }
        let group = messageGroupsRelay.value[indexPath.section]
        guard indexPath.row < group.messages.count else { return false }
        return pinnedMessageIdentifiers.contains(group.messages[indexPath.row].id)
    }

    /// Pins a single message so it floats to the top of the inbox (latest
    /// mode) or to the top of its own group (groups mode). Persisted by
    /// message id; ids of deleted messages are simply ignored at read time.
    func togglePinMessage(at indexPath: IndexPath) {
        guard indexPath.section < messageGroupsRelay.value.count else { return }
        let group = messageGroupsRelay.value[indexPath.section]
        guard indexPath.row < group.messages.count else { return }
        let identifier = group.messages[indexPath.row].id
        var pinned = pinnedMessageIdentifiers
        if pinned.contains(identifier) {
            pinned.remove(identifier)
        } else {
            pinned.insert(identifier)
        }
        UserDefaults.standard.set(Array(pinned), forKey: pinnedMessagesKey)
        applyFilters()
        reloadDataRelay.accept(())
    }

    func transform(input: Input) -> Output {
        input.refresh
            .do(onNext: { [weak self] in
                self?.loadMessages()
            })
            .drive()
            .disposed(by: rx)

        input.searchTextChanged
            .do(onNext: { [weak self] text in
                self?.debounceSearch(text)
            })
            .drive()
            .disposed(by: rx)

        input.filterSelected
            .do(onNext: { [weak self] filter in
                self?.currentFilter = filter
                self?.applyFilters()
            })
            .drive()
            .disposed(by: rx)

        input.itemSelect
            .withLatestFrom(messageGroupsRelay.asDriver()) { indexPath, groups -> StoredMessage? in
                guard indexPath.section < groups.count else { return nil }
                let group = groups[indexPath.section]
                guard indexPath.row < group.messages.count else { return nil }
                return group.messages[indexPath.row]
            }
            .compactMap { $0 }
            .do(onNext: { [weak self] message in
                self?.markAsRead(id: message.id)
                self?.selectedMessageRelay.accept(message)
            })
            .drive()
            .disposed(by: rx)

        input.deleteItem
            .do(onNext: { [weak self] indexPath in
                guard let self = self else { return }
                let message = self.messageAt(indexPath)
                Task {
                    await MessageEngine.shared.deleteMessage(id: message.id)
                    self.loadMessages()
                }
            })
            .drive()
            .disposed(by: rx)

        input.markAllRead
            .do(onNext: { [weak self] in
                Task {
                    let messages = await MessageEngine.shared.getMessages()
                    for message in messages where !message.isRead {
                        await MessageEngine.shared.markAsRead(id: message.id)
                    }
                    self?.loadMessages()
                }
            })
            .drive()
            .disposed(by: rx)

        input.clearAllMessages
            .do(onNext: { [weak self] in
                Task {
                    await MessageEngine.shared.clearAllMessages()
                    UNUserNotificationCenter.current().removeAllDeliveredNotifications()
                    await DefaultBadgeManager().setBadge(0)
                    self?.loadMessages()
                }
            })
            .drive()
            .disposed(by: rx)

        input.sendTestNotification
            .do(onNext: { [weak self] in
                self?.sendTestMessage()
            })
            .drive()
            .disposed(by: rx)

        loadMessages()

        return Output(
            messageGroups: messageGroupsRelay.asDriver(),
            isEmpty: isEmptyRelay.asDriver(),
            selectedMessage: selectedMessageRelay.asDriver(onErrorDriveWith: .empty()),
            unreadCount: unreadCountRelay.asDriver(),
            reloadData: reloadDataRelay.asDriver(onErrorJustReturn: ())
        )
    }

    func refreshData() {
        loadMessages()
    }

    func setDisplayMode(_ displayMode: DisplayMode) {
        guard currentDisplayMode != displayMode else { return }
        currentDisplayMode = displayMode
        applyFilters()
        reloadDataRelay.accept(())
    }

    var showsGroupHeaders: Bool {
        currentDisplayMode == .groups
    }

    func messageAt(_ indexPath: IndexPath) -> StoredMessage {
        let groups = messageGroupsRelay.value
        guard indexPath.section < groups.count else { fatalError("Section out of bounds") }
        let group = groups[indexPath.section]
        guard indexPath.row < group.messages.count else { fatalError("Row out of bounds") }
        return group.messages[indexPath.row]
    }

    func numberOfRows() -> Int {
        return messageGroupsRelay.value.reduce(0) { $0 + $1.messages.count }
    }

    /// All messages in the current display order (groups flattened),
    /// ignoring expansion — collapsed groups stay navigable in detail.
    func orderedMessages() -> [StoredMessage] {
        return messageGroupsRelay.value.flatMap(\.messages)
    }

    func numberOfGroups() -> Int {
        return messageGroupsRelay.value.count
    }

    func isGroupExpanded(_ index: Int) -> Bool {
        guard index < messageGroupsRelay.value.count else { return true }
        return messageGroupsRelay.value[index].isExpanded
    }

    func toggleGroup(_ index: Int) {
        var groups = messageGroupsRelay.value
        guard index < groups.count else { return }
        groups[index].isExpanded.toggle()
        messageGroupsRelay.accept(groups)
    }

    func groupHeaderTitle(_ index: Int) -> String {
        guard index < messageGroupsRelay.value.count else { return "" }
        return messageGroupsRelay.value[index].name
    }

    func groupIdentifier(_ index: Int) -> String {
        guard index < messageGroupsRelay.value.count else { return "" }
        return messageGroupsRelay.value[index].identifier
    }

    func groupHasUnread(_ index: Int) -> Bool {
        guard index < messageGroupsRelay.value.count else { return false }
        return messageGroupsRelay.value[index].unreadCount > 0
    }

    func numberOfRowsInGroup(_ index: Int) -> Int {
        guard index < messageGroupsRelay.value.count else { return 0 }
        // Rows persist for collapsed groups; the controller expresses collapse
        // as an animated height morph instead of removing rows.
        return messageGroupsRelay.value[index].messages.count
    }

    /// Whether a row's content should be visible (group expanded or latest mode).
    func isRowRevealed(at indexPath: IndexPath) -> Bool {
        guard showsGroupHeaders, indexPath.section < messageGroupsRelay.value.count else { return true }
        return messageGroupsRelay.value[indexPath.section].isExpanded
    }

    func numberOfMessagesInGroup(_ index: Int) -> Int {
        guard index < messageGroupsRelay.value.count else { return 0 }
        return messageGroupsRelay.value[index].messages.count
    }

    func messageIndexPath(globalRow row: Int) -> (group: Int, localRow: Int)? {
        var offset = 0
        for (gi, group) in messageGroupsRelay.value.enumerated() where group.isExpanded {
            if row >= offset && row < offset + group.messages.count {
                return (gi, row - offset)
            }
            offset += group.messages.count
        }
        return nil
    }

    private func debounceSearch(_ text: String) {
        searchDebounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.searchText = text
            self?.applyFilters()
            self?.reloadDataRelay.accept(())
        }
        searchDebounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    private func loadMessages() {
        Task { [weak self] in
            guard let self = self else { return }

            var messages: [StoredMessage] = []

            let isUITesting = ProcessInfo.processInfo.isWebBridgeKitUITesting

            if isUITesting {
                let fallbackKey = "SuperCache_Messages"
                if let data = UserDefaults.standard.data(forKey: fallbackKey),
                   let decoded = try? JSONDecoder().decode([StoredMessage].self, from: data) {
                    messages = decoded
                }
            } else {
                messages = await MessageEngine.shared.getMessages()
                if messages.isEmpty {
                    let fallbackKey = "SuperCache_Messages"
                    if let data = UserDefaults.standard.data(forKey: fallbackKey),
                       let decoded = try? JSONDecoder().decode([StoredMessage].self, from: data) {
                        messages = decoded
                    }
                }
            }

            let loadedMessages = messages
            await MainActor.run {
                self.messagesRelay.accept(loadedMessages)
                self.applyFilters()
                self.reloadDataRelay.accept(())
            }
        }
    }

    private func applyFilters() {
        // Channel scoping comes first and drives the unread count too, so
        // the「全部已读」button and every badge surface count exactly what
        // the visible inbox can show (legacy untagged records stay in the
        // official view inside messagesForActiveChannel).
        var messages = DrelPushChannelStore.shared.messagesForActiveChannel(messagesRelay.value)
        unreadCountRelay.accept(messages.filter { !$0.isRead }.count)

        switch currentFilter {
        case .all:
            break
        case .unread:
            messages = messages.filter { !$0.isRead }
        case .apps:
            messages = messages.filter {
                $0.payload.targetAppId != nil || $0.payload.targetURL != nil
            }
        case .actionRequired:
            messages = messages.filter(\.requiresUserAttention)
        }

        if !searchText.isEmpty {
            messages = messages.filter {
                $0.payload.title.localizedCaseInsensitiveContains(searchText) ||
                $0.payload.body.localizedCaseInsensitiveContains(searchText) ||
                ($0.payload.markdown?.localizedCaseInsensitiveContains(searchText) ?? false) ||
                ($0.payload.subtitle?.localizedCaseInsensitiveContains(searchText) ?? false) ||
                ($0.payload.group?.localizedCaseInsensitiveContains(searchText) ?? false)
            }
        }

        let sortedMessages = messages.sorted { $0.receivedAt > $1.receivedAt }
        // Pinned messages float to the top of the flat list (latest mode);
        // in groups mode Dictionary(grouping:) preserves this relative order,
        // so pinned entries surface at the top of their own group.
        let pinnedIDs = pinnedMessageIdentifiers
        let displayMessages = sortedMessages.filter { pinnedIDs.contains($0.id) }
            + sortedMessages.filter { !pinnedIDs.contains($0.id) }
        let groups: [MessageGroup]
        if currentDisplayMode == .latest {
            groups = displayMessages.isEmpty ? [] : [MessageGroup(name: "", messages: displayMessages)]
        } else {
            let grouped = Dictionary(grouping: displayMessages) { $0.notificationGroupName }
            // Rebuilds happen on every refresh; a user's collapse choice must
            // survive them, otherwise background reloads silently re-expand.
            let previousStates = Dictionary(
                messageGroupsRelay.value.map { ($0.identifier, $0.isExpanded) },
                uniquingKeysWith: { first, _ in first }
            )
            groups = grouped.map { identifier, msgs in
                MessageGroup(
                    identifier: identifier,
                    name: Self.displayName(forGroup: identifier),
                    messages: msgs,
                    isExpanded: previousStates[identifier] ?? true
                )
            }.sorted { lhs, rhs in
                // Pinned groups stay on top; within each bucket keep the
                // recency ordering (and "other" last among unpinned).
                let lhsPinned = pinnedGroupIdentifiers.contains(lhs.identifier)
                let rhsPinned = pinnedGroupIdentifiers.contains(rhs.identifier)
                if lhsPinned != rhsPinned { return lhsPinned }
                if !lhsPinned {
                    if lhs.identifier == "other" { return false }
                    if rhs.identifier == "other" { return true }
                }
                return lhs.mostRecentDate > rhs.mostRecentDate
            }
        }

        messageGroupsRelay.accept(groups)
        isEmptyRelay.accept(messages.isEmpty)
    }

    private func markAsRead(id: String) {
        Task { [weak self] in
            await MessageEngine.shared.markAsRead(id: id)
            self?.loadMessages()
        }
    }

    private func sendTestMessage() {
        Task {
            let payload = MessagePayload(
                title: L10n.tr("inbox.test.title"),
                body: L10n.tr("inbox.test.body_format", DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)),
                channel: "test",
                group: L10n.tr("inbox.test.group")
            )
            guard (try? await MessageEngine.shared.receive(payload)) != nil else { return }
            loadMessages()
        }
    }

    private static func displayName(forGroup identifier: String) -> String {
        switch identifier.lowercased() {
        case "verification-codes": return L10n.tr("inbox.group.verification")
        case "team-chat-linmo": return L10n.tr("inbox.group.team_chat")
        case "login-requests": return L10n.tr("inbox.group.login")
        case "agent-approvals": return L10n.tr("inbox.group.approvals")
        case "agent-tasks": return L10n.tr("inbox.group.tasks")
        case "design-reviews": return L10n.tr("inbox.group.design_reviews")
        case "security-alerts": return L10n.tr("inbox.group.security")
        case "server-alerts": return L10n.tr("inbox.group.server")
        case "system-notices": return L10n.tr("inbox.group.system")
        case "weather-updates": return L10n.tr("inbox.group.weather")
        case "shop-orders": return L10n.tr("inbox.group.orders")
        case "shop-promo": return L10n.tr("inbox.group.promotion")
        case "game-invites": return L10n.tr("inbox.group.invites")
        case "other": return L10n.tr("inbox.group.other")
        default: return identifier.replacingOccurrences(of: "-", with: " ")
        }
    }
}

private extension StoredMessage {
    var requiresUserAttention: Bool {
        payload.requiresUserAction
    }

    var notificationGroupName: String {
        if let group = payload.group?.trimmingCharacters(in: .whitespacesAndNewlines), !group.isEmpty {
            // Preserve the gateway value as a stable identifier. Presentation is resolved
            // separately, so a known Bark/group value can be localized without changing
            // grouping, sort order, or UI-test identifiers.
            return group
        }
        if let appID = payload.targetAppId, !appID.isEmpty {
            return "PWA · \(appID)"
        }
        return "other"
    }
}
