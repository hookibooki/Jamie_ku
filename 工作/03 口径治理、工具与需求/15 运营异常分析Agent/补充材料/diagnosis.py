"""Evaluate already normalized, synthetic or authorized metric inputs locally."""
import json
import math
import sys


def classify(case):
    if case["pipeline_ok"] is False:
        return "technical_anomaly"
    if case["fresh"] is False:
        return "data_anomaly"
    if any(case[key] is not True for key in ("pipeline_ok", "fresh", "comparable", "mature")):
        return "observing"

    sample, minimum, baseline, actual, threshold = (
        case[key] for key in ("sample", "minimum_sample", "baseline", "actual", "relative_threshold")
    )
    for value in (sample, minimum, baseline, actual, threshold):
        if type(value) not in (int, float) or not math.isfinite(value):
            return "observing"
    if minimum <= 0 or sample < minimum or baseline <= 0 or actual < 0 or threshold <= 0:
        return "observing"
    if abs(actual - baseline) / baseline >= threshold:
        return "business_candidate"
    return "normal"


def self_test():
    normal = dict(comparable=True, mature=True, fresh=True, pipeline_ok=True,
                  sample=100, minimum_sample=50, baseline=20, actual=21, relative_threshold=0.25)
    scenarios = [
        ({}, "normal"),
        ({"pipeline_ok": False}, "technical_anomaly"),
        ({"fresh": False}, "data_anomaly"),
        ({"mature": False}, "observing"),
        ({"sample": 12}, "observing"),
        ({"baseline": 0}, "observing"),
        ({"relative_threshold": None}, "observing"),
        ({"comparable": False}, "observing"),
        ({"actual": 25}, "business_candidate"),
    ]
    for edits, expected in scenarios:
        result = classify(normal | edits)
        if result != expected:
            raise AssertionError((edits, expected, result))
    print(f"{len(scenarios)} scenarios passed")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    elif not sys.argv[1:]:
        print(json.dumps({"classification": classify(json.load(sys.stdin))}))
    else:
        sys.exit("Usage: python diagnosis.py [--self-test]")
