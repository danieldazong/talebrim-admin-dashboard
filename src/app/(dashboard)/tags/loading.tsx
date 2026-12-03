import { Skeleton } from "@/components/ui/skeleton";

export default function TagsLoading() {
  return (
    <div className="flex flex-col gap-6">
      <div className="flex flex-col gap-3">
        <Skeleton className="h-3 w-10" />
        <div className="flex items-end justify-between">
          <div className="flex flex-col gap-2">
            <Skeleton className="h-8 w-20" />
            <Skeleton className="h-3 w-96" />
          </div>
          <Skeleton className="h-10 w-24" />
        </div>
      </div>

      {Array.from({ length: 2 }).map((_, card) => (
        <div key={card} className="card flex flex-col gap-4 p-6">
          <Skeleton className="h-8 w-24" />
          {Array.from({ length: 4 }).map((_, row) => (
            <div key={row} className="flex items-center gap-6">
              <Skeleton className="h-4 flex-1" />
              <Skeleton className="h-4 w-32" />
              <Skeleton className="h-4 w-8" />
              <Skeleton className="h-4 w-16" />
              <Skeleton className="h-5 w-9" />
              <Skeleton className="h-8 w-8 shrink-0" />
            </div>
          ))}
        </div>
      ))}
    </div>
  );
}
