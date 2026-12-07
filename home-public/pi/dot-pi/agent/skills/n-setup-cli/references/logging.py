import logging


logging.basicConfig(
    level="WARN",
    format="%(asctime)s [%(levelname)s] %(message)s"
)
logger = logging.getLogger(__name__)

logger.debug("Test")
