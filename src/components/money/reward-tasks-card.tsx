"use client";

import { useState } from "react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { Switch } from "@/components/ui/switch";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { RewardTaskDialog } from "@/components/money/reward-task-dialog";
import { setRewardTaskActive } from "@/app/actions/money";
import type { RewardTask } from "@/types/money";

/** A task's rule in the words an admin reads. */
function ruleWords(rule: RewardTask["rule"]): string {
  if (!rule) return "A rule this screen can't read";
  const n = rule.count.toLocaleString("en-US");
  return rule.type === "follows"
    ? `Follow ${n} series`
    : `Finish ${n} ${rule.count === 1 ? "episode" : "episodes"}`;
}

type OpenDialog = { kind: "create" } | { kind: "edit"; task: RewardTask };

/**
 * The reward tasks (architecture § 14.2). A task is never deleted, only
 * turned off, and its slug never changes: task_claims points at it.
 */
export function RewardTasksCard({
  tasks,
  watchingCap,
}: {
  tasks: RewardTask[];
  /** What a watching task pays at most under the saved ladder (D06). */
  watchingCap: number;
}) {
  const [dialog, setDialog] = useState<OpenDialog | null>(null);
  const nextSort = Math.max(0, ...tasks.map((task) => task.sort)) + 10;

  return (
    <div className="card">
      <div className="card__header p-6 pb-4">
        <div className="flex flex-col gap-1">
          <h2 className="card__header-title">Reward tasks</h2>
          <p className="card__sub-line">
            No task may reward allowing notifications or tracking.
          </p>
        </div>
        <div className="card__header-actions">
          <Button type="button" variant="outline" onClick={() => setDialog({ kind: "create" })}>
            Add task
          </Button>
        </div>
      </div>

      {tasks.length === 0 ? (
        <p className="card__sub-line px-6 pb-6">No reward tasks yet. Add the first one.</p>
      ) : (
        <div className="table-wrapper">
          <Table className="table-fixed">
            <TableHeader>
              <TableRow>
                <TableHead className="w-[28%]">Task</TableHead>
                <TableHead className="w-[22%]">Rule</TableHead>
                <TableHead className="w-[11%]">Cadence</TableHead>
                <TableHead className="w-[12%]">Coins</TableHead>
                <TableHead className="w-[8%]">Order</TableHead>
                <TableHead className="w-[9%]">On</TableHead>
                <TableHead className="w-[10%]" />
              </TableRow>
            </TableHeader>
            <TableBody>
              {tasks.map((task) => (
                <RewardTaskRow
                  key={task.slug}
                  task={task}
                  watchingCap={watchingCap}
                  onEdit={() => setDialog({ kind: "edit", task })}
                />
              ))}
            </TableBody>
          </Table>
        </div>
      )}

      {dialog && (
        <RewardTaskDialog
          task={dialog.kind === "edit" ? dialog.task : null}
          nextSort={nextSort}
          watchingCap={watchingCap}
          onClose={() => setDialog(null)}
        />
      )}
    </div>
  );
}

function RewardTaskRow({
  task,
  watchingCap,
  onEdit,
}: {
  task: RewardTask;
  watchingCap: number;
  onEdit: () => void;
}) {
  const [pending, setPending] = useState(false);
  const capped = task.rule?.type === "episodes_finished" && task.coins > watchingCap;

  async function handleActive(isActive: boolean) {
    setPending(true);
    try {
      const result = await setRewardTaskActive(task.slug, isActive);
      if (!result.ok) toast.error(result.formError);
    } catch {
      toast.error("Couldn't reach the database. Check your connection and try again.");
    }
    setPending(false);
  }

  return (
    <TableRow className={task.isActive ? undefined : "text-muted"}>
      <TableCell>
        <span className="block break-words text-body">{task.label}</span>
        <span className="block truncate font-mono text-mono text-muted" title={task.slug}>
          {task.slug}
        </span>
      </TableCell>
      <TableCell>
        <span className="break-words text-body">{ruleWords(task.rule)}</span>
      </TableCell>
      <TableCell>
        <span className="text-body">{task.cadence === "daily" ? "Daily" : "Once"}</span>
      </TableCell>
      <TableCell>
        <span className="font-mono text-mono">{task.coins.toLocaleString("en-US")}</span>
        {capped && (
          <span className="block whitespace-nowrap text-helper text-muted">Pays {watchingCap}</span>
        )}
      </TableCell>
      <TableCell>
        <span className="font-mono text-mono">{task.sort}</span>
      </TableCell>
      <TableCell>
        <Switch
          checked={task.isActive}
          onCheckedChange={(isActive) => void handleActive(isActive)}
          disabled={pending}
          aria-label={`${task.label} is on`}
        />
      </TableCell>
      <TableCell>
        <div className="flex justify-end">
          <Button
            type="button"
            variant="muted"
            size="sm"
            onClick={onEdit}
            aria-label={`Edit ${task.label}`}
          >
            Edit
          </Button>
        </div>
      </TableCell>
    </TableRow>
  );
}
