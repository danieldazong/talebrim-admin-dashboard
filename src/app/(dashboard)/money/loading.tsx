import { Skeleton } from "@/components/ui/skeleton";

/** Shaped like Money's cards: packs, the three settings cards, tasks. */
export default function MoneyLoading() {
  return (
    <div className="flex flex-col gap-6">
      <div className="flex flex-col gap-3">
        <Skeleton className="h-3 w-12" />
        <div className="flex items-end justify-between">
          <Skeleton className="h-8 w-24" />
          <Skeleton className="h-10 w-32" />
        </div>
      </div>

      <div className="flex max-w-[720px] flex-col gap-6">
        <TableCardSkeleton />
        <div className="card flex flex-col gap-4 p-6">
          <Skeleton className="h-8 w-40" />
          <div className="grid grid-cols-7 gap-2">
            {Array.from({ length: 7 }).map((_, day) => (
              <Skeleton key={day} className="h-10" />
            ))}
          </div>
          <Skeleton className="h-10 w-32" />
        </div>
        {Array.from({ length: 2 }).map((_, card) => (
          <div key={card} className="card flex flex-col gap-4 p-6">
            <Skeleton className="h-8 w-48" />
            <Skeleton className="h-10 w-32" />
            <Skeleton className="h-10 w-32" />
          </div>
        ))}
        <TableCardSkeleton />
      </div>
    </div>
  );
}

function TableCardSkeleton() {
  return (
    <div className="card flex flex-col gap-4 p-6">
      <div className="flex items-end justify-between">
        <Skeleton className="h-8 w-36" />
        <Skeleton className="h-10 w-32" />
      </div>
      {Array.from({ length: 3 }).map((_, row) => (
        <div key={row} className="flex items-center gap-6">
          <Skeleton className="h-4 flex-1" />
          <Skeleton className="h-4 w-12" />
          <Skeleton className="h-4 w-12" />
          <Skeleton className="h-5 w-24" />
          <Skeleton className="h-5 w-9" />
          <Skeleton className="h-8 w-14 shrink-0" />
        </div>
      ))}
    </div>
  );
}
