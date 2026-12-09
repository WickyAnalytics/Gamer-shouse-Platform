import { getBuildStore } from "@/features/catalog/server";
import { homeSeed } from "@/features/catalog/slices";
import { HomePage } from "@/features/homepage/HomePage";

export default async function Page() {
  return <HomePage seed={homeSeed(await getBuildStore())} />;
}
