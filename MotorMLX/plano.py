"""Divide um modelo entre dois Macs.

uso: plano.py <modelo> <conversa> <máximo daqui> <máximo do outro> <quanto queremos aqui>   (em bytes)
O primeiro Mac responde e fica com as últimas camadas. O outro fica com as primeiras.
"""

import json
import sys

from omlx.cluster import planner as P
from omlx.cluster.deployment import ClusterDeployment, ClusterHost
from omlx.utils.model_loading import maybe_apply_pre_load_patches

EXTRA = 800_000_000  # o que o motor ocupa além do modelo, em cada Mac

model = sys.argv[1]
context, here, other, want = map(int, sys.argv[2:6])
maybe_apply_pre_load_patches(model)
layout = P.inspect_safetensors_layout(model)
mtp = False
try:
    with_head = P.with_mtp_head(layout)
    mtp = with_head is not layout and with_head != layout
    layout = with_head
except P.PlanningError:
    pass
count = len(layout.layer_weight_bytes)
kind = json.load(open(model + "/config.json")).get("model_type", "")
step = 4 if kind == "qwen4_moe" else 1
nodes = [
    P.NodeBudget("este", here - EXTRA, rank=0, role="headless", memory_guard_tier="custom"),
    P.NodeBudget("outro", other - EXTRA, rank=1, role="headless", memory_guard_tier="custom"),
]
best = None
for cut in range(step, count, step):
    try:
        plan = P._finish_pipeline_plan(
            layout, nodes, (nodes[1], nodes[0]), [(0, cut), (cut, count)],
            workload_profile="interactive", microbatch_size=1, context_tokens=context,
            optimization="memory", engram_ssd_offload=True,
        )
    except P.PlanningError:
        continue
    gb = {a.rank: a.planned_weight_bytes + a.kv_cache_bytes for a in plan.assignments}
    # o mais perto do que queremos aqui, com 5% de tolerância; se nenhum couber assim, o que menos passa
    over = gb[0] + EXTRA - want * 1.05
    score = (over > 0, abs(over))
    if best is None or score < best[0]:
        best = (score, cut, plan, gb)
if best is None:
    print(json.dumps({"erro": "nao cabe"}))
    sys.exit(0)
_, cut, plan, gb = best
hosts = (ClusterHost("este", "127.0.0.1", ("127.0.0.1",)), ClusterHost("outro", "x@127.0.0.1", ("127.0.0.1",)))
made = ClusterDeployment("monitormac", model, "ring", hosts, plan.assignments, plan.plan_hash)
print(json.dumps({
    "plano": made.encode_worker_plan(), "marca": plan.plan_hash, "camadas": [count - cut, cut],
    "bytes": [gb[0] + EXTRA, gb[1] + EXTRA], "mtp": mtp,
}))
