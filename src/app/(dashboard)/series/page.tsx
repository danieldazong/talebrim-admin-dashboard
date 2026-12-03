import { PageHeader } from "@/components/shell/page-header";
import { QueryErrorCard } from "@/components/shell/query-error-card";
import { NewSeriesButton } from "@/components/series/new-series-button";
import { SeriesTable } from "@/components/series/series-table";
import { getSeriesList } from "@/lib/series-queries";
import { serverSupabase } from "@/lib/server-supabase";

export default async function SeriesPage() {
  const result = await getSeriesList(await serverSupabase());

  return (
    <div className="flex flex-col gap-6">
      <PageHeader
        breadcrumbs={[{ label: "Series" }]}
        title="Series"
        action={<NewSeriesButton />}
      />

      {result.ok ? (
        <SeriesTable rows={result.data} />
      ) : (
        <QueryErrorCard
          message={result.error}
          kind={result.kind}
          retryHref="/series"
        />
      )}
    </div>
  );
}
