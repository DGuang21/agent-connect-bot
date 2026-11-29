import Foundation

@main struct DiffTests {
    static func main() {
        let sample = ["diff --git a/src/app.ts b/src/app.ts", "--- a/src/app.ts", "+++ b/src/app.ts", "@@ -1,3 +1,4 @@", " keep", "-old", "+new", "+added",
                      "diff --git a/new.md b/new.md", "new file mode 100644", "--- /dev/null", "+++ b/new.md", "+hello",
                      "diff --git a/gone.txt b/gone.txt", "deleted file mode 100644", "--- a/gone.txt", "+++ /dev/null", "-bye",
                      "diff --git a/a.txt b/b.txt", "rename from a.txt", "rename to b.txt"].joined(separator: "\n")
        let files = DiffFile.parse(sample)
        precondition(files.map(\.path) == ["src/app.ts", "new.md", "gone.txt", "b.txt"], "paths \(files.map(\.path))")
        precondition(files.map(\.kind) == [.update, .add, .delete, .rename], "kinds")
        precondition(files[0].additions == 2 && files[0].deletions == 1 && files[3].oldPath == "a.txt", "counts and rename")
        precondition(DiffFile.parse("").isEmpty)
        let changes = DiffFile.fromChanges([["path": "a.ts", "kind": ["type": "update"], "diff": "@@\n-x\n+y\n+z"], ["path": "old.ts", "kind": ["type": "update", "move_path": "new.ts"], "diff": ""]])
        precondition(changes.map(\.path) == ["a.ts", "new.ts"] && changes[0].additions == 2 && changes[0].deletions == 1 && changes[1].kind == .rename && changes[1].oldPath == "old.ts", "fileChange mapping")
        let write = DiffFile.fromToolCall(name: "Write", input: ["file_path": "/p/a.md", "content": "l1\nl2"])
        precondition(write.count == 1 && write[0].kind == .add && write[0].additions == 2 && write[0].deletions == 0, "Write tool")
        let edit = DiffFile.fromToolCall(name: "Edit", input: ["file_path": "/p/b.ts", "old_string": "a\nb", "new_string": "a\nc"])
        precondition(edit.count == 1 && edit[0].additions == 1 && edit[0].deletions == 1, "Edit tool")
        precondition(DiffFile.fromToolCall(name: "Bash", input: ["command": "ls"]).isEmpty, "non-edit tools are ignored")
        print("Diff model: unified diff parsing, fileChange mapping and edit-tool diffs passed")
    }
}
