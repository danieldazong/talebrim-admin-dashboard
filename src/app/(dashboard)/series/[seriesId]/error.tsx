"use client";

import { RouteErrorCard } from "@/components/shell/route-error-card";

export default function SeriesEditorError({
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
      breadcrumbs={[{ label: "Series", href: "/series" }, { label: "Error" }]}
      parentHref="/series"
      parentLabel="Series"
      context="this series"
    />
  );
}
