import Link from "next/link";
import { clerkClient } from "@clerk/nextjs/server";
import { isClerkAPIResponseError } from "@clerk/nextjs/errors";
import { PageHeader } from "@/components/shell/page-header";
import { QueryErrorCard } from "@/components/shell/query-error-card";
import { ViewerLookup } from "@/components/viewers/viewer-lookup";
import {
  ViewerSummaryView,
  type ClerkAccountState,
} from "@/components/viewers/viewer-summary";
import { requireAdmin } from "@/lib/auth";
import { CLERK_USER_ID_PATTERN } from "@/lib/money-schema";
import { getAppConfig, getViewerSummary } from "@/lib/money-queries";
import { serverSupabase } from "@/lib/server-supabase";

const BREADCRUMBS = [{ label: "Viewer support", href: "/viewers" }, { label: "Viewer" }];

/**
 * Asks Clerk only whether the account exists: nothing it returns is shown.
 * A 404 is "no account"; any other failure is "couldn't check", never "none".
 */
async function clerkAccount(userId: string): Promise<ClerkAccountState> {
  try {
    const clerk = await clerkClient();
    await clerk.users.getUser(userId);
    return "exists";
  } catch (error) {
    if (isClerkAPIResponseError(error) && error.status === 404) return "missing";
    console.error(
      "Viewer support could not check an account with Clerk:",
      isClerkAPIResponseError(error) ? error.status : "no response",
    );
    return "failed";
  }
}

export default async function ViewerPage({
  params,
}: {
  params: Promise<{ userId: string }>;
}) {
  // Guarded here too, not only by the layout: the Clerk lookup below uses the
  // secret key, and the guard belongs beside the resource it protects.
  await requireAdmin();

  const { userId: raw } = await params;
  const userId = decodeURIComponent(raw);

  if (!CLERK_USER_ID_PATTERN.test(userId)) {
    return (
      <div className="flex flex-col gap-6">
        <PageHeader breadcrumbs={BREADCRUMBS} title="Viewer support" />
        <div className="card flex max-w-[720px] flex-col gap-3 p-6">
          <h2 className="card__header-title">That isn&apos;t a Clerk user id</h2>
          <p className="card__sub-line">A Clerk user id starts with user_, then letters and numbers.</p>
          <Link href="/viewers" className="w-fit text-body text-text underline underline-offset-2">
            Look up another viewer
          </Link>
        </div>
      </div>
    );
  }

  const client = await serverSupabase();
  const [account, summary, config] = await Promise.all([
    clerkAccount(userId),
    getViewerSummary(client, userId),
    getAppConfig(client),
  ]);

  if (!summary.ok) {
    return (
      <div className="flex flex-col gap-6">
        <PageHeader breadcrumbs={BREADCRUMBS} title={userId} />
        <div className="max-w-[720px]">
          <QueryErrorCard
            message={summary.error}
            kind={summary.kind}
            retryHref={`/viewers/${userId}`}
          />
        </div>
      </div>
    );
  }

  const { data } = summary;
  const hasRows =
    data.account !== null ||
    data.lots.length > 0 ||
    data.transactions.length > 0 ||
    data.unlocks.length > 0 ||
    data.plan !== null;

  if (account === "missing" && !hasRows) {
    return (
      <div className="flex flex-col gap-6">
        <PageHeader breadcrumbs={BREADCRUMBS} title="Viewer support" />
        <div className="flex max-w-[720px] flex-col gap-6">
          <div className="card flex flex-col gap-2 p-6">
            <h2 className="card__header-title">No Talebrim account has this id</h2>
            <p className="break-all font-mono text-mono text-muted">{userId}</p>
          </div>
          <ViewerLookup initialId={userId} />
        </div>
      </div>
    );
  }

  return (
    <ViewerSummaryView
      summary={data}
      account={account}
      earnedCoinExpiryDays={config.ok ? config.data.earnedCoinExpiryDays : null}
      renderedAt={new Date().toISOString()}
    />
  );
}
