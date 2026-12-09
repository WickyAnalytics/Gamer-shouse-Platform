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
