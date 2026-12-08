"""Validate the independently emitted and macro initializer observations."""
import hashlib
import json

_SCHEMA = "swifttla.initial-failure-proof-v15"
_COLUMNS = {
    "plans": ("nativeInitializersSHA256", b"NativeInitializers"),
    "prefixes": ("nativePrefixOrdersSHA256", b"NativePrefixOrders"),
    "order": ("nativeInitializationOrderSHA256", b"NativeInitializationOrder"),
    "seeds": ("nativeControlSeedsSHA256", b"NativeControlSeeds"),
}


def _digest(data):
    return hashlib.sha256(data).hexdigest()


def validate_instance_initializers(case, report, proof, *, fresh=False):
    instance = case / "instance-native-initial-source.swift"
    comparison = case / "instance-native-initial-comparison.json"
    instance_hash = report.get("instanceNativeSourceSHA256")
    comparison_hash = report.get("instanceNativeComparisonSHA256")
    if report.get("schema") != _SCHEMA:
        if fresh or instance_hash or comparison_hash or instance.exists() or comparison.exists():
            raise ValueError("unbound instance native initializer evidence")
        return
    files = comparison.read_bytes()
    if (_digest(instance.read_bytes()) != instance_hash
            or _digest(files) != comparison_hash):
        raise ValueError("instance native initializer source or comparison binding differs")
    text = proof.read_bytes().splitlines()
    projections = {}
    for key, (field, operator) in _COLUMNS.items():
        prefix = operator + b" == "
        definitions = [line[len(prefix):] for line in text if line.startswith(prefix)]
        if len(definitions) != 1 or _digest(definitions[0]) != report.get(field):
            raise ValueError(f"initializer projection differs: {key}")
        projections[key] = report[field]
    expected = {
        "instanceNativeSourceSHA256": instance_hash,
        "macroNativeSourceSHA256": report["nativeSourceSHA256"],
        "instanceProjectionSHA256": projections,
        "macroProjectionSHA256": projections,
    }
    if json.loads(files) != expected:
        raise ValueError("instance and macro initializer projections differ")
