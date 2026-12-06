from app.tools.node_client import NodeApiClient


class MedicationSafetyContextTool:
    """A fixed tool (never an LLM-chosen call): the asking elder's own structured medication data,
    which Node authorized before calling Python. Used at query time only — personal records are
    never written to the shared vector knowledge base."""

    name = "get_medication_safety_context"

    def __init__(self, node_client: NodeApiClient):
        self._node_client = node_client

    async def run(self, elder_id: str) -> dict:
        return await self._node_client.get_medication_safety_context(elder_id)
