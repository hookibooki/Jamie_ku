import { useEffect, useRef } from "react";
import * as monaco from "monaco-editor";
export function CodeDiff({
  original,
  modified,
  language = "sql",
  onStats,
}: {
  original: string;
  modified: string;
  language?: string;
  onStats?: (added: number, removed: number) => void;
}) {
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const left = monaco.editor.createModel(original, language),
      right = monaco.editor.createModel(modified, language);
    const e = monaco.editor.createDiffEditor(ref.current!, {
      theme: "workbench-light",
      readOnly: true,
      renderSideBySide: true,
      fontSize: 12,
      minimap: { enabled: false },
      automaticLayout: true,
      scrollBeyondLastLine: false,
    });
    e.setModel({ original: left, modified: right });
    const subscription = e.onDidUpdateDiff(() => {
      let added = 0,
        removed = 0;
      for (const c of e.getLineChanges() ?? []) {
        if (c.modifiedEndLineNumber > 0)
          added += c.modifiedEndLineNumber - c.modifiedStartLineNumber + 1;
        if (c.originalEndLineNumber > 0)
          removed += c.originalEndLineNumber - c.originalStartLineNumber + 1;
      }
      onStats?.(added, removed);
    });
    return () => {
      subscription.dispose();
      e.setModel(null);
      e.dispose();
      left.dispose();
      right.dispose();
    };
  }, [original, modified, language]);
  return <div className="code-diff" ref={ref} />;
}
