import { PageHeader } from "@/components/shell/page-header";
import { QueryErrorCard } from "@/components/shell/query-error-card";
import { TagsScreen } from "@/components/tags/tags-screen";
import { getTags } from "@/lib/series-queries";
import { serverSupabase } from "@/lib/server-supabase";

export default async function TagsPage() {
  const result = await getTags(await serverSupabase());

  if (!result.ok) {
    return (
      <div className="flex flex-col gap-6">
        <PageHeader breadcrumbs={[{ label: "Tags" }]} title="Tags" />
        <QueryErrorCard
          message={result.error}
          kind={result.kind}
          retryHref="/tags"
        />
      </div>
    );
  }

  return <TagsScreen tags={result.data} />;
}
