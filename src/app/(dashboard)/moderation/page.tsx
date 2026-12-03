import Link from "next/link";
import { ModeratedList } from "@/components/moderation/moderated-list";
import { ModerationTabs, type ModerationView } from "@/components/moderation/moderation-tabs";
import {
  ViewerComments,
  ViewerCommentsLookup,
} from "@/components/moderation/viewer-comments";
import { WaitingList } from "@/components/moderation/waiting-list";
import { PageHeader } from "@/components/shell/page-header";
import { QueryErrorCard } from "@/components/shell/query-error-card";
import { ageLabel } from "@/lib/age";
import { clerkUserIdSchema } from "@/lib/money-schema";
import {
  getCommentsEnabled,
  getModeratedComments,
  getModerationQueue,
  getViewerComments,
} from "@/lib/moderation-queries";
import { serverSupabase } from "@/lib/server-supabase";
import type { QueryResult } from "@/lib/queries";

type SearchParams = Promise<Record<string, string | string[] | undefined>>;

const first = (value: string | string[] | undefined) =>
  Array.isArray(value) ? value[0] : value;

/**
 * Moderation (architecture § 14.2; D14): the comments viewers reported, the
 * ones hidden or removed, and one viewer's comments. Three views of one
 * screen, kept in the address (`?view=hidden`, `?view=viewer&viewer=<id>`),
 * each one list that the page scrolls. No ember: every decision belongs to
 * one comment.
 */
export default async function ModerationPage({ searchParams }: { searchParams: SearchParams }) {
  const params = await searchParams;
  const viewerParam = first(params.viewer)?.trim() ?? "";
  const requested = first(params.view);
  const view: ModerationView =
    viewerParam !== "" || requested === "viewer"
      ? "viewer"
      : requested === "hidden"
        ? "hidden"
        : "waiting";

  const client = await serverSupabase();
  const [enabled, body] = await Promise.all([
    getCommentsEnabled(client),
    view === "waiting"
      ? waitingView(client)
      : view === "hidden"
        ? hiddenView(client)
        : viewerView(client, viewerParam),
  ]);

  return (
    <div className="flex flex-col gap-6">
      <PageHeader
        breadcrumbs={[{ label: "Moderation" }]}
        title="Moderation"
        subLine={<StatusLine enabled={enabled} />}
      />
      <ModerationTabs view={view} />
      <div className="flex max-w-[880px] flex-col gap-6">{body}</div>
    </div>
  );
}

function StatusLine({ enabled }: { enabled: QueryResult<boolean> }) {
  return (
    <>
      {enabled.ok
        ? enabled.data
          ? "Comments are on."
          : "Comments are off."
        : "Couldn't check whether comments are on."}{" "}
      <Link href="/app-settings" className="underline underline-offset-2 hover:text-text">
        Change in App settings
      </Link>
    </>
  );
}

type Client = Awaited<ReturnType<typeof serverSupabase>>;

async function waitingView(client: Client) {
  const queue = await getModerationQueue(client);
  if (!queue.ok) {
    return <QueryErrorCard message={queue.error} kind={queue.kind} retryHref="/moderation" />;
  }
  // How long ago each first report came in, worked out here so the page and
  // the browser draw the same words.
  const comments = queue.data.map((comment) => ({
    ...comment,
    firstReportAge: comment.reportedAt ? ageLabel(comment.reportedAt) : "",
  }));
  return <WaitingList comments={comments} />;
}

async function hiddenView(client: Client) {
  const lists = await getModeratedComments(client);
  if (!lists.ok) {
    return (
      <QueryErrorCard message={lists.error} kind={lists.kind} retryHref="/moderation?view=hidden" />
    );
  }
  return <ModeratedList lists={lists.data} />;
}

async function viewerView(client: Client, viewerParam: string) {
  if (viewerParam === "") {
    return <ViewerCommentsLookup initialId="" initialError={null} />;
  }

  const id = clerkUserIdSchema.safeParse(viewerParam);
  if (!id.success) {
    return (
      <ViewerCommentsLookup
        initialId={viewerParam}
        initialError={id.error.issues[0]?.message ?? "Enter a Clerk user id"}
      />
    );
  }

  const page = await getViewerComments(client, id.data, null);
  return (
    <>
      <ViewerCommentsLookup initialId={id.data} initialError={null} />
      {page.ok ? (
        <ViewerComments key={id.data} userId={id.data} page={page.data} />
      ) : (
        <QueryErrorCard
          message={page.error}
          kind={page.kind}
          retryHref={`/moderation?view=viewer&viewer=${id.data}`}
        />
      )}
    </>
  );
}
