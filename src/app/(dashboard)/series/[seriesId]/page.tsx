import { notFound } from "next/navigation";
import { z } from "zod";
import { Breadcrumbs } from "@/components/shell/breadcrumbs";
import { QueryErrorCard } from "@/components/shell/query-error-card";
import { SeriesEditor } from "@/components/series/series-editor";
import { getSeries, getSeriesEpisodes, getTags } from "@/lib/series-queries";
import { serverSupabase } from "@/lib/server-supabase";

export default async function SeriesEditorPage({
  params,
}: {
  params: Promise<{ seriesId: string }>;
}) {
  const { seriesId } = await params;

  // An address that isn't an id names no series. Postgres would refuse it as a
  // failed read, which is not what it is.
  if (!z.string().uuid().safeParse(seriesId).success) notFound();

  const client = await serverSupabase();
  const [series, tags, episodes] = await Promise.all([
    getSeries(client, seriesId),
    getTags(client),
    getSeriesEpisodes(client, seriesId),
  ]);

  // notFound() for an absent row only: a failed read is an error, not a 404.
  if (series.ok && !series.data) notFound();

  const failed = [series, tags, episodes].find((result) => !result.ok);

  if (!series.ok || !series.data || !tags.ok || !episodes.ok) {
    return (
      <div className="flex flex-col gap-6">
        <Breadcrumbs
          items={[{ label: "Series", href: "/series" }, { label: "Error" }]}
        />
        {failed && !failed.ok && (
          <QueryErrorCard
            message={failed.error}
            kind={failed.kind}
            retryHref={`/series/${seriesId}`}
          />
        )}
      </div>
    );
  }

  return (
    <SeriesEditor
      key={series.data.id}
      series={series.data}
      tags={tags.data}
      episodes={episodes.data}
    />
  );
}
