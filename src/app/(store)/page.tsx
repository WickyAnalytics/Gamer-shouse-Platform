import { getBuildStore } from "@/features/catalog/server";
import { homeSeed } from "@/features/catalog/slices";
import { HomePage } from "@/features/homepage/HomePage";
import { JellyMark } from "@/components/brand/HouseMark";

export default async function Page() {
  return <HomePage seed={homeSeed(await getBuildStore())} mark={<JellyMark size={52} />} />;
}
