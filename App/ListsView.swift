import ClientModel
import MastodonAPI
import SwiftUI

/// Your lists, to add, change and delete them. Each row opens its
/// members; Edit and Delete are actions on it.
struct ListsView: View {
	let client: MastodonClient
	/// Called after a change, so the Timelines tab shows it.
	let changed: () async -> Void
	@State private var manager: ListManager
	@State private var editing: ListEditRequest?
	@State private var deleting: MastodonList?
	@Environment(\.feedback) private var feedback
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	init(client: MastodonClient, changed: @escaping () async -> Void) {
		self.client = client
		self.changed = changed
		_manager = State(initialValue: ListManager(client: client))
	}

	var body: some View {
		content
			.navigationTitle("Lists")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button {
						editing = ListEditRequest(draft: ListDraft())
					} label: {
						Label("New list", systemImage: "plus")
					}
				}
			}
			.task { await manager.load() }
			.sheet(item: $editing) { request in
				ListEditView(draft: request.draft) { draft in
					let problem = await manager.save(draft)
					if problem == nil {
						await changed()
					}
					return problem
				}
			}
			.confirmationDialog("Delete \(deleting?.title ?? "the list")?", isPresented: Binding(
				get: { deleting != nil },
				set: { if !$0 { deleting = nil } }
			), titleVisibility: .visible) {
				Button("Delete", role: .destructive) {
					if let list = deleting {
						delete(list)
					}
				}
			}
	}

	@ViewBuilder
	private var content: some View {
		switch manager.phase {
		case .loading:
			ProgressView("Loading lists…")
		case .failed(let message):
			ContentUnavailableView {
				Label("Couldn't load your lists", systemImage: "exclamationmark.triangle")
			} description: {
				Text(message)
			} actions: {
				Button("Try again") {
					Task { await manager.load() }
				}
			}
		case .loaded:
			if manager.lists.isEmpty {
				ContentUnavailableView("No lists", systemImage: "list.bullet", description: Text("Lists gather posts from people you choose."))
			} else {
				List(manager.lists) { list in
					NavigationLink {
						ListMembersView(members: ListMembers(list: list, client: client))
					} label: {
						Text(list.title)
					}
					// Listed in reverse: Edit, then Delete.
					.accessibilityActions {
						Button("Delete") { deleting = list }
						Button("Edit") { editing = ListEditRequest(draft: ListDraft(editing: list)) }
					}
					.swipeActions {
						if !voiceOverEnabled {
							Button("Delete", role: .destructive) { deleting = list }
							Button("Edit") { editing = ListEditRequest(draft: ListDraft(editing: list)) }
						}
					}
				}
			}
		}
	}

	private func delete(_ list: MastodonList) {
		Task {
			if let problem = await manager.delete(list) {
				feedback?.failed()
				AccessibilityNotification.Announcement(problem).post()
			} else {
				feedback?.done()
				AccessibilityNotification.Announcement("Deleted \(list.title).").post()
				await changed()
			}
		}
	}
}

struct ListEditRequest: Identifiable {
	let id = UUID()
	let draft: ListDraft
}

/// A list's name, which replies it shows, and whether its posts stay
/// out of Home.
private struct ListEditView: View {
	@State var draft: ListDraft
	let save: (ListDraft) async -> String?
	@State private var saving = false
	@State private var problem: String?
	@Environment(\.dismiss) private var dismiss
	@Environment(\.feedback) private var feedback

	var body: some View {
		NavigationStack {
			Form {
				TextField("Name", text: $draft.title)
				Picker("Replies shown", selection: $draft.repliesPolicy) {
					ForEach(ListDraft.policies, id: \.self) { policy in
						Text(ListDraft.name(policy)).tag(policy)
					}
				}
				.pickerStyle(.menu)
				Toggle("Leave these posts out of Home", isOn: $draft.exclusive)
				if let problem {
					Text(problem)
				}
			}
			.navigationTitle(draft.listID == nil ? "New list" : "Edit list")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Save") {
						saving = true
						Task {
							let failure = await save(draft)
							saving = false
							if let failure {
								problem = failure
								feedback?.failed()
								AccessibilityNotification.Announcement(failure).post()
							} else {
								feedback?.done()
								dismiss()
							}
						}
					}
					.disabled(saving)
				}
			}
		}
	}
}

/// Who's on a list, with Remove on each, and a search of people you
/// follow to add.
private struct ListMembersView: View {
	@State var members: ListMembers
	@State private var query = ""
	@Environment(\.feedback) private var feedback
	@Environment(PostAppearance.self) private var appearance: PostAppearance?

	var body: some View {
		List {
			Section {
				Text("Add people you follow")
					.font(.headline)
					.accessibilityAddTraits(.isHeader)
				TextField("Name or handle", text: $query)
					.autocorrectionDisabled()
					.textInputAutocapitalization(.never)
				ForEach(members.candidates) { account in
					Button {
						change { await members.add(account) }
					} label: {
						person(account)
					}
					.accessibilityLabel("Add \(name(account)), \(account.acct)")
				}
			}
			Section {
				Text("On the list")
					.font(.headline)
					.accessibilityAddTraits(.isHeader)
				switch members.phase {
				case .loading:
					ProgressView()
				case .failed(let message):
					Text(message)
				case .loaded:
					if members.members.isEmpty {
						Text("No one yet.")
					}
					ForEach(members.members) { account in
						person(account)
							.accessibilityElement(children: .combine)
							.accessibilityAction(named: "Remove") {
								change { await members.remove(account) }
							}
					}
					.onDelete { offsets in
						for index in offsets where members.members.indices.contains(index) {
							let account = members.members[index]
							change { await members.remove(account) }
						}
					}
				}
			}
		}
		.navigationTitle(members.list.title)
		.navigationBarTitleDisplayMode(.inline)
		.task { await members.load() }
		.task(id: query) {
			// Searches once typing pauses.
			try? await Task.sleep(for: .milliseconds(400))
			guard !Task.isCancelled else { return }
			await members.search(query)
		}
	}

	private func person(_ account: Account) -> some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(name(account))
				.foregroundStyle(.primary)
			Text(account.acct)
				.font(.subheadline)
				.foregroundStyle(.primary)
		}
	}

	private func name(_ account: Account) -> String {
		AccountListModel.name(for: account, settings: appearance?.text ?? .default)
	}

	private func change(_ action: @escaping @MainActor () async -> String) {
		Task {
			let said = await action()
			if said.hasPrefix("Couldn't") {
				feedback?.failed()
			} else {
				feedback?.done()
			}
			AccessibilityNotification.Announcement(said).post()
		}
	}
}

/// From a profile: a switch per list for whether this person is on it.
struct ListMembershipView: View {
	let name: String
	@State var membership: ListMembership
	@Environment(\.dismiss) private var dismiss
	@Environment(\.feedback) private var feedback

	var body: some View {
		NavigationStack {
			Group {
				switch membership.phase {
				case .loading:
					ProgressView("Loading lists…")
				case .failed(let message):
					ContentUnavailableView("Couldn't load your lists", systemImage: "exclamationmark.triangle", description: Text(message))
				case .loaded:
					if membership.lists.isEmpty {
						ContentUnavailableView("No lists", systemImage: "list.bullet", description: Text("Make one from the Timelines tab."))
					} else {
						List(membership.lists) { list in
							Toggle(list.title, isOn: Binding(
								get: { membership.memberOf.contains(list.id) },
								set: { _ in toggle(list) }
							))
						}
					}
				}
			}
			.navigationTitle("Lists for \(name)")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .confirmationAction) {
					Button("Done") { dismiss() }
				}
			}
			.task { await membership.load() }
		}
	}

	private func toggle(_ list: MastodonList) {
		Task {
			let said = await membership.toggle(list)
			// The switch says whether they're on it; only a failure is said.
			if said.hasPrefix("Couldn't") {
				feedback?.failed()
				AccessibilityNotification.Announcement(said).post()
			} else {
				feedback?.done()
			}
		}
	}
}
