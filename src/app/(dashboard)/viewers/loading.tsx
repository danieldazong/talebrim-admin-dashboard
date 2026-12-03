import { Skeleton } from "@/components/ui/skeleton";

/** Shaped like the lookup card. */
export default function ViewersLoading() {
  return (
    <div className="flex flex-col gap-6">
      <div className="flex flex-col gap-3">
        <Skeleton className="h-3 w-24" />
        <Skeleton className="h-8 w-44" />
        <Skeleton className="h-3 w-96" />
      </div>
      <div className="card flex max-w-[720px] flex-col gap-2 p-6">
        <Skeleton className="h-3 w-24" />
        <div className="flex gap-2">
          <Skeleton className="h-10 w-full max-w-[420px]" />
          <Skeleton className="h-10 w-24" />
        </div>
        <Skeleton className="h-3 w-64" />
      </div>
    </div>
  );
}
