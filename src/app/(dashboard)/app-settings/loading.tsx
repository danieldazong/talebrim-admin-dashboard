import { Skeleton } from "@/components/ui/skeleton";

/** Shaped like App settings' four cards. */
export default function AppSettingsLoading() {
  return (
    <div className="flex flex-col gap-6">
      <div className="flex flex-col gap-3">
        <Skeleton className="h-3 w-20" />
        <div className="flex items-end justify-between">
          <div className="flex flex-col gap-2">
            <Skeleton className="h-8 w-36" />
            <Skeleton className="h-3 w-80" />
          </div>
          <Skeleton className="h-10 w-32" />
        </div>
      </div>

      <div className="flex max-w-[720px] flex-col gap-6">
        {[2, 1, 1, 6].map((fields, card) => (
          <div key={card} className="card flex flex-col gap-4 p-6">
            <Skeleton className="h-8 w-48" />
            {Array.from({ length: fields }).map((_, field) => (
              <div key={field} className="flex flex-col gap-1.5">
                <Skeleton className="h-3 w-40" />
                <Skeleton className="h-10 w-32" />
              </div>
            ))}
          </div>
        ))}
      </div>
    </div>
  );
}
