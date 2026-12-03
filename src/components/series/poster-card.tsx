"use client";

import { useRef, useState } from "react";
import Image from "next/image";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import {
  createPosterUploadUrl,
  removeSeriesPoster,
  setSeriesPoster,
} from "@/app/actions/series";
import { formatBytes } from "@/lib/catalog";
import { COVER_CACHE_CONTROL, prepareCover } from "@/lib/cover-image";
import type { Poster } from "@/types/series";

const ACCEPTED_TYPES = ["image/jpeg", "image/png", "image/webp"];
/** The uploaded file's limit, the bucket's. It applies after compression. */
const MAX_BYTES = 2 * 1024 * 1024;
/** The chosen file's limit. A 20 MB source compresses far below `MAX_BYTES`. */
const MAX_SOURCE_BYTES = 20 * 1024 * 1024;
const TARGET_RATIO = 2 / 3;
const RATIO_TOLERANCE = 0.02;
const REQUEST_TIMEOUT_MS = 20_000;

const NETWORK_ERROR =
  "Couldn't reach the database. Check your connection and try again.";

class TimeoutError extends Error {}

/** Reaches the card's failed state when a request never settles (see the cover card). */
function withTimeout<T>(promise: Promise<T>, message: string): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(
      () => reject(new TimeoutError(message)),
      REQUEST_TIMEOUT_MS,
    );
    promise.then(
      (value) => {
        clearTimeout(timer);
        resolve(value);
      },
      (error) => {
        clearTimeout(timer);
        reject(error);
      },
    );
  });
}

/**
 * The cover card's helper, copied: XHR because only it reports upload progress,
 * and straight to Storage, never through the app server.
 */
function uploadToSignedUrl(
  url: string,
  file: File,
  onProgress: (uploadedBytes: number) => void,
): Promise<{ ok: true } | { ok: false; message: string }> {
  return new Promise((resolve) => {
    const request = new XMLHttpRequest();
    request.open("PUT", url, true);
    request.setRequestHeader("Content-Type", file.type);
    request.setRequestHeader("Cache-Control", COVER_CACHE_CONTROL);

    request.upload.onprogress = (event) => {
      if (event.lengthComputable) onProgress(event.loaded);
    };
    request.onload = () => {
      if (request.status >= 200 && request.status < 300) {
        resolve({ ok: true });
      } else if (request.status === 400 || request.status === 403) {
        resolve({ ok: false, message: "The upload link expired. Try again." });
      } else {
        resolve({
          ok: false,
          message: `Storage rejected the upload (${request.status}).`,
        });
      }
    };
    request.onerror = () =>
      resolve({ ok: false, message: "Network error during upload." });
    request.onabort = () =>
      resolve({ ok: false, message: "Upload cancelled." });

    request.send(file);
  });
}

type CardState =
  | { status: "idle" }
  | { status: "preparing" }
  | { status: "uploading"; uploadedBytes: number; totalBytes: number }
  | { status: "persisting" }
  | { status: "failed"; message: string };

/** A prepared file on its way to Storage, or one whose upload failed. */
type PendingPoster = {
  file: File;
  previewUrl: string;
  width: number;
  height: number;
};

export function PosterCard({
  seriesId,
  poster,
}: {
  seriesId: string;
  poster: Poster | null;
}) {
  const fileInputRef = useRef<HTMLInputElement>(null);
  const [state, setState] = useState<CardState>({ status: "idle" });
  const [pending, setPending] = useState<PendingPoster | null>(null);
  const [confirmingRemove, setConfirmingRemove] = useState(false);
  const [removing, setRemoving] = useState(false);
  const [removeError, setRemoveError] = useState<string | null>(null);

  const busy =
    state.status === "preparing" ||
    state.status === "uploading" ||
    state.status === "persisting" ||
    removing;

  const displayed = pending
    ? { url: pending.previewUrl, width: pending.width, height: pending.height }
    : poster;

  const ratio =
    displayed?.width && displayed.height
      ? displayed.width / displayed.height
      : null;
  const offRatio =
    ratio !== null &&
    Math.abs(ratio - TARGET_RATIO) / TARGET_RATIO > RATIO_TOLERANCE;

  function discardPending() {
    if (pending) URL.revokeObjectURL(pending.previewUrl);
    setPending(null);
  }

  async function handleFileChange(event: React.ChangeEvent<HTMLInputElement>) {
    const source = event.target.files?.[0];
    // So the same file can be picked again after it was fixed on disk.
    event.target.value = "";
    if (!source) return;

    if (!ACCEPTED_TYPES.includes(source.type)) {
      toast.error(`${source.name} isn't a JPG, PNG or WebP image.`);
      return;
    }
    if (source.size > MAX_SOURCE_BYTES) {
      toast.error(
        `${source.name} is ${formatBytes(source.size)}. Choose an image of 20 MB or smaller.`,
      );
      return;
    }

    setState({ status: "preparing" });
    const { file, width, height } = await prepareCover(source, {
      webpOnly: true,
    });
    setState({ status: "idle" });

    if (width === 0) {
      toast.error(`${source.name} couldn't be read as an image.`);
      return;
    }
    if (file.type !== "image/webp") {
      toast.error(
        "This browser can't save WebP, which posters need. Use Chrome or Edge.",
      );
      return;
    }
    if (file.size > MAX_BYTES) {
      toast.error(
        `${file.name} is ${formatBytes(file.size)}. Posters must be 2 MB or smaller.`,
      );
      return;
    }

    discardPending();
    const next = {
      file,
      width,
      height,
      previewUrl: URL.createObjectURL(file),
    };
    setPending(next);
    await upload(next);
  }

  /**
   * Uploads, then points the series at the object. Each action is raced against
   * a timeout, so a stalled connection reaches the failed state rather than
   * leaving the bar where it was.
   */
  async function upload(next: PendingPoster) {
    const totalBytes = next.file.size;
    setState({ status: "uploading", uploadedBytes: 0, totalBytes });

    try {
      const signed = await withTimeout(
        createPosterUploadUrl({
          seriesId,
          contentType: next.file.type,
          sizeBytes: next.file.size,
        }),
        "Timed out starting the upload. Check your connection and try again.",
      );
      if (!signed.ok) {
        setState({ status: "failed", message: signed.formError });
        return;
      }

      const uploaded = await uploadToSignedUrl(
        `${process.env.NEXT_PUBLIC_SUPABASE_URL}/storage/v1/object/upload/sign/posters/${signed.data.path}?token=${signed.data.token}`,
        next.file,
        (uploadedBytes) =>
          setState({ status: "uploading", uploadedBytes, totalBytes }),
      );
      if (!uploaded.ok) {
        setState({ status: "failed", message: uploaded.message });
        return;
      }

      // The object exists; only now may the row point at it.
      setState({ status: "persisting" });

      const persisted = await withTimeout(
        setSeriesPoster({
          seriesId,
          path: signed.data.path,
          width: next.width,
          height: next.height,
        }),
        "Timed out saving the poster. Try again.",
      );
      if (!persisted.ok) {
        setState({ status: "failed", message: persisted.formError });
        return;
      }

      // setSeriesPoster() revalidated this route, so the stored poster arrives
      // with its answer.
      setState({ status: "idle" });
      setPending(null);
      URL.revokeObjectURL(next.previewUrl);
      toast.success("Poster uploaded.");
    } catch (error) {
      // Any other throw is a failed request, whose own words ("Failed to fetch")
      // mean nothing to an operator.
      setState({
        status: "failed",
        message: error instanceof TimeoutError ? error.message : NETWORK_ERROR,
      });
    }
  }

  async function handleRemove() {
    setRemoveError(null);
    setRemoving(true);

    let result;
    try {
      result = await removeSeriesPoster(seriesId);
    } catch {
      setRemoving(false);
      setRemoveError(NETWORK_ERROR);
      return;
    }

    setRemoving(false);

    if (!result.ok) {
      setRemoveError(result.formError);
      return;
    }

    setConfirmingRemove(false);
    toast.success("Poster removed.");
  }

  function choose() {
    fileInputRef.current?.click();
  }

  return (
    <div id="poster" className="card flex scroll-mt-8 flex-col gap-4 p-6">
      <h2 className="card__header-title">Poster</h2>

      <input
        ref={fileInputRef}
        type="file"
        accept={ACCEPTED_TYPES.join(",")}
        className="hidden"
        disabled={busy}
        onChange={handleFileChange}
      />

      <div className="aspect-[2/3] w-full max-w-[200px] overflow-hidden rounded-input border border-dashed border-border bg-page">
        {state.status === "preparing" ? (
          <div className="flex h-full flex-col items-center justify-center p-4 text-center">
            <p className="text-helper text-muted">Compressing…</p>
          </div>
        ) : state.status === "uploading" ? (
          <div className="flex h-full flex-col items-center justify-center gap-3 p-4 text-center">
            <p className="text-helper text-muted">Uploading…</p>
            <div className="h-1.5 w-full overflow-hidden rounded-full bg-border">
              <div
                className="h-full rounded-full bg-primary transition-all"
                style={{
                  width: `${Math.round((state.uploadedBytes / state.totalBytes) * 100)}%`,
                }}
              />
            </div>
            <p className="font-mono text-mono text-muted">
              {formatBytes(state.uploadedBytes)} / {formatBytes(state.totalBytes)}
            </p>
          </div>
        ) : state.status === "failed" ? (
          <div className="flex h-full flex-col items-center justify-center gap-3 p-4 text-center">
            <p className="text-helper text-destructive">{state.message}</p>
            {pending && (
              <Button
                type="button"
                variant="muted"
                size="sm"
                onClick={() => void upload(pending)}
              >
                Retry
              </Button>
            )}
            <button
              type="button"
              onClick={choose}
              className="text-helper text-muted underline hover:text-text"
            >
              Choose another file
            </button>
          </div>
        ) : displayed ? (
          <Image
            src={displayed.url}
            alt="Poster preview"
            width={400}
            height={600}
            className="h-full w-full object-cover"
            loading="eager"
            unoptimized={pending !== null}
          />
        ) : (
          <div className="flex h-full flex-col items-center justify-center gap-3 p-4 text-center">
            <p className="text-helper text-muted">No poster yet</p>
            <button
              type="button"
              onClick={choose}
              className="rounded-input border border-border bg-card px-3 py-1.5 text-body text-text hover:bg-page"
            >
              Choose file
            </button>
          </div>
        )}
      </div>

      {displayed &&
        (state.status === "idle" || state.status === "persisting") && (
          <>
            {displayed.width && displayed.height && (
              <p className="font-mono text-mono text-muted">
                {displayed.width} × {displayed.height}
              </p>
            )}
            {state.status === "persisting" && (
              <p className="text-helper text-muted">Saving…</p>
            )}
            <div className="flex items-center gap-3">
              <button
                type="button"
                disabled={busy}
                onClick={choose}
                className="text-helper text-muted hover:text-text disabled:opacity-50"
              >
                Replace
              </button>
              <button
                type="button"
                disabled={busy}
                onClick={() => setConfirmingRemove(true)}
                className="text-helper text-destructive hover:underline disabled:opacity-50"
              >
                Remove
              </button>
            </div>
          </>
        )}

      {displayed && offRatio && (
        <p className="field-group__helper">
          This image isn&apos;t 2:3, so its edges are cropped.
        </p>
      )}

      <p className="field-group__helper">
        JPG, PNG or WebP · 2:3 · max 20MB · saved as WebP
      </p>

      <Dialog
        open={confirmingRemove}
        onOpenChange={(open) => {
          if (removing) return;
          setConfirmingRemove(open);
          if (!open) setRemoveError(null);
        }}
      >
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Remove this poster?</DialogTitle>
            <DialogDescription>
              The image is deleted from storage and the series shows the
              placeholder. This can&apos;t be undone.
            </DialogDescription>
          </DialogHeader>
          {removeError && (
            <p className="field-group__helper field-group__helper--error">
              {removeError}
            </p>
          )}
          <DialogFooter>
            <Button
              variant="muted"
              disabled={removing}
              onClick={() => setConfirmingRemove(false)}
            >
              Cancel
            </Button>
            <Button
              variant="destructive"
              disabled={removing}
              onClick={handleRemove}
            >
              {removing ? "Removing…" : "Remove poster"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}
