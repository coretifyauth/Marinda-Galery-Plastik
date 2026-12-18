import { PromotionProgramDetailView } from "./view";

export default async function PromotionProgramDetailPage({
  params,
}: {
  params: Promise<{ id: string }>;
}) {
  const { id } = await params;
  return <PromotionProgramDetailView id={id} />;
}
