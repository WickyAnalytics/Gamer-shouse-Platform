// Uploads to the public Storage bucket "site" (pictures, GIFs, short videos). Images are shrunk to 1800 px first.
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/types/database";
import { STORAGE_BUCKET } from "@/lib/site";

async function shrink(file: File, max = 1800): Promise<File> {
  if (!/^image\/(png|jpe?g|webp)$/.test(file.type)) return file;
  const bmp = await createImageBitmap(file);
  const k = Math.min(1, max / Math.max(bmp.width, bmp.height));
  if (k === 1 && file.size < 400_000) return file;
  const cv = document.createElement("canvas");
  cv.width = Math.round(bmp.width * k);
  cv.height = Math.round(bmp.height * k);
  cv.getContext("2d")?.drawImage(bmp, 0, 0, cv.width, cv.height);
  const type = file.type === "image/png" ? "image/png" : "image/webp";
  const blob = await new Promise<Blob | null>((res) => cv.toBlob(res, type, 0.88));
  return blob && blob.size < file.size ? new File([blob], file.name.replace(/\.\w+$/, type === "image/png" ? ".png" : ".webp"), { type }) : file;
}

/** folder: the team's own folder (team id), a team leader's team id, or "boosters/<user id>". Returns the public URL. */
export async function uploadFile(db: SupabaseClient<Database>, file: File, folder: string): Promise<string> {
  if (file.type.startsWith("video/") && file.size > 48e6) throw new Error("That video is over 48 MB. Make it shorter or smaller, or paste a link to it instead.");
  const f = file.type.startsWith("image/") ? await shrink(file) : file;
  const path = `${folder}/uploads/${Date.now()}-${f.name.toLowerCase().replace(/[^a-z0-9.]+/g, "-")}`;
  const { error } = await db.storage.from(STORAGE_BUCKET).upload(path, f, { contentType: f.type || "application/octet-stream", upsert: false });
  if (error) throw new Error(error.message);
  return db.storage.from(STORAGE_BUCKET).getPublicUrl(path).data.publicUrl;
}

// Private bucket "order-proofs" (20_closeout.sql): booster proof and payment screenshots. Only admins, the order's team
// leaders and the booster on the job can open them, through short-lived signed links.
export const PROOF_BUCKET = "order-proofs";
/** kind "work" = the booster's proof, "payout" = the admin's payment screenshot. Returns the file path (not a URL). */
export async function uploadProof(db: SupabaseClient<Database>, file: File, orderId: string, kind: "work" | "payout"): Promise<string> {
  if (!/^image\/(png|jpe?g|webp)$/.test(file.type)) throw new Error("Use a screenshot: PNG, JPG or WebP.");
  const f = await shrink(file, 2400);
  if (f.size > 8e6) throw new Error("That screenshot is over 8 MB. Crop it or save it as JPG.");
  const ext = f.type === "image/png" ? "png" : f.type === "image/webp" ? "webp" : "jpg";
  const path = `${orderId}/${kind}/${Date.now()}-${Math.random().toString(36).slice(2, 8)}.${ext}`;
  const { error } = await db.storage.from(PROOF_BUCKET).upload(path, f, { contentType: f.type, upsert: false });
  if (error) throw new Error(error.message);
  return path;
}
/** A link that works for 10 minutes, or null if the person may not see the file. */
export async function proofUrl(db: SupabaseClient<Database>, path: string): Promise<string | null> {
  const { data } = await db.storage.from(PROOF_BUCKET).createSignedUrl(path, 600);
  return data?.signedUrl ?? null;
}

// Private bucket "id-checks" (52): the ID and selfie of a new booster or seller. The sender can't read them back; only the owner
// and Members admins can, until they decide. Then the photos are deleted.
const ID_BUCKET = "id-checks";
export async function uploadIdPhoto(db: SupabaseClient<Database>, file: File, userId: string, kind: "doc" | "selfie"): Promise<string> {
  if (!/^image\/(png|jpe?g|webp)$/.test(file.type)) throw new Error("Use a photo: JPG, PNG or WebP.");
  const f = await shrink(file, 2400);
  if (f.size > 8e6) throw new Error("That photo is over 8 MB. Take it again with a smaller size.");
  const path = `${userId}/${kind}/${Date.now()}-${Math.random().toString(36).slice(2, 8)}.${f.type === "image/png" ? "png" : f.type === "image/webp" ? "webp" : "jpg"}`;
  const { error } = await db.storage.from(ID_BUCKET).upload(path, f, { contentType: f.type, upsert: false });
  if (error) throw new Error(error.message);
  return path;
}
/** A link that works for 2 minutes, or null. */
export async function idPhotoUrl(db: SupabaseClient<Database>, path: string): Promise<string | null> {
  const { data } = await db.storage.from(ID_BUCKET).createSignedUrl(path, 120);
  return data?.signedUrl ?? null;
}
/** True when every photo is gone. */
export async function deleteIdPhotos(db: SupabaseClient<Database>, paths: string[]): Promise<boolean> {
  if (!paths.length) return true;
  const { data, error } = await db.storage.from(ID_BUCKET).remove(paths);
  return !error && (data?.length ?? 0) >= paths.length;
}
