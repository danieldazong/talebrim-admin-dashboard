import { Skeleton } from "@/components/ui/skeleton";

/** Shaped like one viewer's summary: the coins card, then the tables. */
export default function ViewerLoading() {
  return (
    <div className="flex flex-col gap-6">
      <div className="flex flex-col gap-3">
        <Skeleton className="h-3 w-40" />
        <Skeleton className="h-3 w-36" />
        <div className="flex items-end justify-between">
          <Skeleton className="h-8 w-80" />
          <Skeleton className="h-10 w-32" />
        </div>
      </div>

      <div className="flex max-w-[1040px] flex-col gap-6">
        <div className="card flex flex-col gap-6 p-6">
          <Skeleton className="h-8 w-24" />
          <div className="grid grid-cols-4 gap-4">
            {Array.from({ length: 4 }).map((_, stat) => (
              <div key={stat} className="flex flex-col gap-2">
                <Skeleton className="h-3 w-20" />
                <Skeleton className="h-6 w-16" />
              </div>
            ))}
          </div>
          <Skeleton className="h-4 w-64" />
        </div>
        {Array.from({ length: 3 }).map((_, card) => (
          <div key={card} className="card flex flex-col gap-4 p-6">
            <Skeleton className="h-8 w-28" />
            {Array.from({ length: 4 }).map((_, row) => (
              <div key={row} className="flex items-center gap-6">
                <Skeleton className="h-4 w-40" />
                <Skeleton className="h-4 w-20" />
                <Skeleton className="h-4 w-16" />
                <Skeleton className="h-4 flex-1" />
              </div>
            ))}
          </div>
        ))}
      </div>
    </div>
  );
}
