/// The field-level audit trail (HGuard.Audit.*): the default watches, a change made by Humidity Guard
/// recorded with who and why, and a change made outside it noticed by the scan, without a user.
Class HGuard.Test.AuditTest Extends %UnitTest.TestCase
{

/// A product the replay does not need: Gift Basket and Wrap Set.
Parameter PRODUCT = "PART016";

Method TestDefaultWatches()
{
	set list = ##class(HGuard.Audit.Watch).List(), found = ""
	for i = 0:1:list.%Size() - 1 {
		set w = list.%Get(i)
		if w.enabled && w.available set found = found_$listbuild(w.object_"."_w.field)
	}
	for f = "ProductInventory.storageZone", "ProductInventory.quantity", "SupplyShipmentLine.receivingZone", "Product.criticalHumidity" {
		do $$$AssertTrue($listfind(found, f), f_" is watched")
	}
	do $$$AssertNotTrue(##class(HGuard.Audit.Watch).Valid("Product; DROP", "name"), "object names are checked")
	do $$$AssertNotTrue(##class(HGuard.Audit.Watch).Valid("Product", "noSuchField"), "unknown fields are refused")
	do $$$AssertTrue(##class(HGuard.Audit.Watch).Valid("Product", "shelfLife"), "any stored field of an SCO object can be watched")
}

Method TestChangeByHumidityGuardIsRecorded()
{
	set before = ##class(HGuard.Audit.Trail).Value("Product", "criticalHumidity", ..#PRODUCT)
	set context = {"who":"unit-test", "channel":"Unit test", "reason":"Check the audit trail", "issue":"TEST-ISSUE", "decision":"A"}
	set sc = ##class(HGuard.Audit.Trail).Change("Product", ..#PRODUCT, "criticalHumidity", before + 1, "sql", context, .result)
	do $$$AssertStatusOK(sc, "change through the trail")
	do $$$AssertTrue(result.changed, "the value changed")
	set last = ##class(HGuard.Audit.Trail).Changes({"object":"Product", "uid":(..#PRODUCT), "field":"criticalHumidity"}, 1).%Get(0)
	do $$$AssertEquals(+last.from, +before)
	do $$$AssertEquals(+last.to, before + 1)
	do $$$AssertEquals(last.changedBy, "unit-test")
	do $$$AssertEquals(last.issueUid, "TEST-ISSUE")
	do $$$AssertNotTrue(last.detected, "made by Humidity Guard, not detected")
	// the scan does not record it a second time
	do ##class(HGuard.Audit.Trail).Scan(.detected)
	set again = ##class(HGuard.Audit.Trail).Changes({"object":"Product", "uid":(..#PRODUCT), "field":"criticalHumidity"}, 1).%Get(0)
	do $$$AssertEquals(again.id, last.id, "no second entry for the same change")
	// put it back
	set sc = ##class(HGuard.Audit.Trail).Change("Product", ..#PRODUCT, "criticalHumidity", before, "sql", {"who":"unit-test", "channel":"Unit test", "reason":"Put the value back"}, .result)
	do $$$AssertStatusOK(sc, "change back")
}

Method TestChangeOutsideIsDetected()
{
	do ##class(HGuard.Audit.Trail).Scan()
	set before = ##class(HGuard.Audit.Trail).Value("Product", "criticalHumidity", ..#PRODUCT)
	// a change straight in SQL, as another application would make it
	set rs = ##class(%SQL.Statement).%ExecDirect(, "UPDATE SC_Data.Product SET criticalHumidity = ? WHERE uid = ?", before + 2, ..#PRODUCT)
	do $$$AssertEquals(rs.%SQLCODE, 0, "UPDATE")
	// the production's own scan (HGuard Field Audit, every minute) may notice it first; either way one entry
	set sc = ##class(HGuard.Audit.Trail).Scan(.detected)
	do $$$AssertStatusOK(sc, "scan")
	set last = ##class(HGuard.Audit.Trail).Changes({"object":"Product", "uid":(..#PRODUCT), "field":"criticalHumidity"}, 1).%Get(0)
	do $$$AssertEquals(+last.to, before + 2)
	do $$$AssertTrue(last.detected, "marked as noticed by the scan")
	do $$$AssertEquals(last.changedBy, "", "IRIS keeps no user for it")
	do $$$AssertEquals(last.channel, "Outside Humidity Guard")
	// put it back the same way
	set rs = ##class(%SQL.Statement).%ExecDirect(, "UPDATE SC_Data.Product SET criticalHumidity = ? WHERE uid = ?", before, ..#PRODUCT)
	do ##class(HGuard.Audit.Trail).Scan()
}

Method TestApiPath()
{
	do $$$AssertEquals(##class(HGuard.Audit.Trail).ApiPath("ProductInventory"), "productinventories")
	do $$$AssertEquals(##class(HGuard.Audit.Trail).ApiPath("SupplyShipmentLine"), "supplyshipmentlines")
	do $$$AssertEquals(##class(HGuard.Audit.Trail).ApiPath("Product"), "products")
}

}
