/// Only retain the group fields needed for confirmation, not the message bodies.
protocol InboxDeletionGroup {
    var identifier: String { get }
    var name: String { get }
    var messageIDs: [String] { get }
}

struct InboxGroupDeletion {
    private let channelID: String
    private let groupID: String
    private let messageIDs: [String]
    let title: String
    var count: Int { messageIDs.count }

    init?<Group: InboxDeletionGroup>(groupID: String, channelID: String, groups: [Group]) {
        guard let group = groups.first(where: { $0.identifier == groupID }) else { return nil }
        let ids = group.messageIDs
        guard !ids.isEmpty else { return nil }
        self.channelID = channelID
        self.groupID = groupID
        messageIDs = ids
        title = group.name
    }

    /// Delete only records included in the prompt that still belong to this
    /// group. Refreshes can reorder the list or deliver a new message.
    func confirmedIDs<Group: InboxDeletionGroup>(channelID: String, groups: [Group]) -> [String] {
        guard channelID == self.channelID,
              let group = groups.first(where: { $0.identifier == groupID }) else { return [] }
        let currentIDs = Set(group.messageIDs)
        return messageIDs.filter(currentIDs.contains)
    }
}
