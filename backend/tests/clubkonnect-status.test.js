const assert = require("node:assert/strict");
const ck = require("../src/services/clubkonnectBills.provider");

const cases = [
  [{ status: "ORDER_COMPLETED", statuscode: "200", remark: "Success" }, "SUCCESS"],
  [{ status: "ORDER_COMPLETED", statuscode: "201", remark: "Network Unresponsive" }, "PENDING"],
  [{ status: "ORDER_COMPLETED", statuscode: "299", remark: "Unspecified Error" }, "PENDING"],
  [{ status: "ORDER_ERROR", statuscode: "417", remark: "INSUFFICIENT_BALANCE" }, "FAILED"],
  [{ status: "ORDER_ERROR", statuscode: "412", remark: "INSUFFICIENT_APIAMOUNT" }, "PENDING"],
  [{ status: "ORDER_CANCELLED", statuscode: "509" }, "FAILED"],
  [{ status: "ORDER_PROCESSING", statuscode: "300" }, "PENDING"],
];

for (const [response, expected] of cases) {
  assert.equal(ck.normalizeStatus(response), expected, JSON.stringify(response));
}

console.log(`Passed ${cases.length} ClubKonnect status classification tests.`);
