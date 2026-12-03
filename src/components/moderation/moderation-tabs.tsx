"use client";

import { useRouter } from "next/navigation";
import { SegmentedControl } from "@/components/ui/segmented-control";

export type ModerationView = "waiting" | "hidden" | "viewer";

const VIEWS = [
  { value: "waiting", label: "Waiting" },
  { value: "hidden", label: "Hidden and removed" },
  { value: "viewer", label: "By viewer" },
];

/** The three views of Moderation, kept in the address so a reload or a link keeps the view. */
export function ModerationTabs({ view }: { view: ModerationView }) {
  const router = useRouter();
  return (
    <SegmentedControl
      aria-label="Moderation view"
      value={view}
      options={VIEWS}
      onChange={(next) => router.push(next === "waiting" ? "/moderation" : `/moderation?view=${next}`)}
    />
  );
}
