import Link from "next/link";
import { Button } from "@/components/ui/button";
import { Breadcrumbs } from "@/components/shell/breadcrumbs";

/** An id that matches no series, or an address that isn't an id. */
export default function SeriesNotFound() {
  return (
    <div className="flex flex-col gap-6">
      <Breadcrumbs
        items={[{ label: "Series", href: "/series" }, { label: "Not found" }]}
      />
      <div className="card flex flex-col gap-3 p-6">
        <h1 className="text-page-title">Series not found</h1>
        <p className="card__sub-line">
          This series doesn&apos;t exist or may have been removed.
        </p>
        <div>
          <Button asChild variant="outline">
            <Link href="/series">Back to Series</Link>
          </Button>
        </div>
      </div>
    </div>
  );
}
