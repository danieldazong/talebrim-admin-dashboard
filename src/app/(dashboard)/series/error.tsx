"use client";

import { RouteErrorCard } from "@/components/shell/route-error-card";

export default function SeriesError({
  error,
  retry,
}: {
  error: Error & { digest?: string };
  retry: () => void;
}) {
  return (
    <RouteErrorCard
      error={error}
      retry={retry}
      breadcrumbs={[{ label: "Series" }]}
      parentHref="/"
      parentLabel="Dashboard"
      context="your series"
    />
  );
}
