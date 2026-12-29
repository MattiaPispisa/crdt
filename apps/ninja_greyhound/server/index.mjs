import "../../greyhound_worker/js/prelude.mjs";
import "./build/main.js";
import worker, { RoomDO } from "../../greyhound_worker/js/worker.mjs";

export { RoomDO };
export default worker;
