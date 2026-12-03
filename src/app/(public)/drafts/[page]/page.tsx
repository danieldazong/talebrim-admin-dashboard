import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { PublicDocumentView } from "@/components/public/public-document";
import { DRAFT_PAGES } from "@/data/public-pages-draft";
import { requireAdmin } from "@/lib/auth";

// The drafts of the public pages (D15), for admins to read before D34
// publishes them. In `(public)`, so a draft looks as the published page will,
// header and footer included; the footer's links open the published pages.

/** One title for every draft, so the page names nothing before the sign-in check. */
export const metadata: Metadata = {
  title: "Draft · Talebrim",
  robots: { index: false, follow: false },
};

export default async function DraftPage({ params }: { params: Promise<{ page: string }> }) {
  // Before anything else: the drafts are for admins only.
  await requireAdmin();

  const { page } = await params;
  const draft = DRAFT_PAGES.find((document) => document.path === `/${page}`);
  if (!draft) notFound();

  return (
    <>
      <p className="mb-6 text-helper text-muted">
        Draft, not published. Links inside open the published pages.
      </p>
      <PublicDocumentView document={draft} />
    </>
  );
}
