import { Skeleton } from "@/components/ui/skeleton";

/** Shaped like Moderation: the header, the three views' control, then comment rows. */
export default function ModerationLoading() {
  return (
    <div className="flex flex-col gap-6">
      <div className="flex flex-col gap-3">
        <Skeleton className="h-3 w-20" />
        <Skeleton className="h-8 w-36" />
        <Skeleton className="h-3 w-64" />
      </div>
      <Skeleton className="h-10 w-[380px]" />

      <div className="card flex max-w-[880px] flex-col">
        {Array.from({ length: 3 }).map((_, row) => (
          <div key={row} className="flex flex-col gap-3 border-b border-border p-6 last:border-0">
            <div className="flex items-center gap-3">
              <Skeleton className="h-6 w-16" />
              <Skeleton className="h-3 w-40" />
              <Skeleton className="h-3 w-48" />
            </div>
            <Skeleton className="h-4 w-full" />
            <Skeleton className="h-4 w-2/3" />
            <Skeleton className="h-3 w-56" />
            <div className="flex gap-2">
              <Skeleton className="h-8 w-16" />
              <Skeleton className="h-8 w-20" />
              <Skeleton className="h-8 w-36" />
            </div>
          </div>
        ))}
      </div>
    </div>
  );
}
