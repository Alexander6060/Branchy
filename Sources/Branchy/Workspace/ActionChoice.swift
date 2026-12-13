import SwiftUI

struct ActionChoice: View {
    let title: String
    let values: [String]
    @Binding var selection: String
    var label: (String) -> String = { $0 }

    @State private var expanded = false
    @State private var search = ""

    var body: some View {
        VStack(spacing: 6) {
            Button {
                search = ""
                expanded.toggle()
            } label: {
                HStack {
                    Text(title).foregroundStyle(Color.branchyDetail)
                    Spacer()
                    Text(label(selection)).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold())
                }.padding(.horizontal, 10).frame(height: 34).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded {
                if values.count > 4 {
                    BranchySearch("Filter choices", text: $search, autoFocus: true)
                }
                let query = BranchQuery(search)
                let matches = values.filter { query.score(label($0)) != nil }
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if matches.isEmpty { Text("No matches").foregroundStyle(Color.branchyDetail) }
                        ForEach(matches, id: \.self) { value in
                            Button {
                                selection = value
                                expanded = false
                            } label: {
                                HStack {
                                    Text(label(value)).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if value == selection { Image(systemName: "checkmark") }
                                }.padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
                            }.buttonStyle(.plain).modifier(HoverRow(selected: value == selection))
                        }
                    }
                }.frame(height: CGFloat(min(4, max(1, matches.count))) * 30)
            }
        }.padding(expanded ? 5 : 0)
            .background(Color.branchyCanvas, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.branchyLine))
    }
}
