import { useCallback, useLayoutEffect, useState } from "react";
import {
  ReactFlow,
  applyNodeChanges,
  type Node,
  type NodeChange,
  type ReactFlowProps,
} from "@xyflow/react";

// Keep React Flow's measured/dragging/selection state out of the persisted document.
// Rebuilding nodes from the document on each pointer move discards measurements,
// temporarily hides nodes and restarts layout while the drag is still in progress.
export function WorkflowCanvas({
  nodes: models = [],
  onNodesChange,
  ...props
}: ReactFlowProps) {
  const [nodes, setNodes] = useState<Node[]>(models);
  useLayoutEffect(() => {
    setNodes((previous) => {
      const byId = new Map(previous.map((node) => [node.id, node]));
      return models.map((model) => ({ ...byId.get(model.id), ...model }));
    });
  }, [models]);
  const changeNodes = useCallback(
    (changes: NodeChange[]) => {
      // Apply all changes, including dimensions and dragging, rather than just x/y.
      setNodes((previous) => applyNodeChanges(changes, previous));
      onNodesChange?.(changes);
    },
    [onNodesChange],
  );
  return <ReactFlow {...props} nodes={nodes} onNodesChange={changeNodes} />;
}
