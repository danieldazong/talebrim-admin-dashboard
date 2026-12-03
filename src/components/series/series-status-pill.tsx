import type { SeriesStatus } from "@/types/series";

const PILL: Record<SeriesStatus, { label: string; className: string }> = {
  draft: { label: "Draft", className: "status-pill--warn" },
  published: { label: "Published", className: "status-pill--ok" },
};

export function SeriesStatusPill({ status }: { status: SeriesStatus }) {
  const { label, className } = PILL[status];
  return <span className={`status-pill ${className} w-fit`}>{label}</span>;
}
