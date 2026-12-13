"""Helpers for stable Earthdata identifiers across earthaccess versions."""


def producer_granule_id(result):
    """Return the producer filename, removing an optional collection prefix."""
    value = result["umm"]["GranuleUR"]
    return value.rsplit(":", 1)[-1]
