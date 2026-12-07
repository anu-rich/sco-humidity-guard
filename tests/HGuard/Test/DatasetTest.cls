/// The contest dataset as loaded into SC_Data, checked against the CSV files themselves.
Class HGuard.Test.DatasetTest Extends %UnitTest.TestCase
{

/// Contest file and SC_Data table, written out here rather than taken from the loader.
Parameter FILES = "locations.csv:Location,carriers.csv:Carrier,customers.csv:Customer,suppliers.csv:Supplier,products.csv:Product,BOM.csv:BOM,inventoryThresholds.csv:InventoryThreshold,productInventory.csv:ProductInventory,demandPlan.csv:DemandPlan,purchaseOrders.csv:PurchaseOrder,purchaseOrderLines.csv:PurchaseOrderLine,supplyShipments.csv:SupplyShipment,supplyShipmentLines.csv:SupplyShipmentLine,salesOrders.csv:SalesOrder,salesOrderLines.csv:SalesOrderLine,salesShipments.csv:SalesShipment,salesShipmentLines.csv:SalesShipmentLine";

Method TestEveryFileLoaded()
{
	set dir = ##class(HGuard.Setup).Home()_"data/contest/", total = 0
	for i = 1:1:$length(..#FILES, ",") {
		set pair = $piece(..#FILES, ",", i), file = $piece(pair, ":", 1), table = $piece(pair, ":", 2)
		set lines = ..DataLines(dir_file), total = total + lines
		do $$$AssertEquals(##class(HGuard.Data.Loader).Count(table), lines, table_" has one row per line of "_file)
	}
	do $$$AssertEquals(total, 30938, "the contest files hold 30,938 data rows")
}

Method TestDeliveryDateFillsActualArrival()
{
	// SCO's shipment cubes read actualTimeOfArrival, so DeliveryDate fills both columns
	set sql = "SELECT SUM(CASE WHEN deliveredDateTime IS NOT NULL THEN 1 ELSE 0 END) AS delivered, "_
		"SUM(CASE WHEN actualTimeOfArrival IS NOT NULL THEN 1 ELSE 0 END) AS arrived FROM SC_Data.SupplyShipment"
	set rs = ##class(%SQL.Statement).%ExecDirect(, sql)
	do rs.%Next()
	do $$$AssertEquals(rs.%Get("delivered"), 1667, "1,667 supply shipments are delivered")
	do $$$AssertEquals(rs.%Get("arrived"), rs.%Get("delivered"), "each has an actual arrival time")
}

Method TestCoordinatesSplit()
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT latitude, longitude, name FROM SC_Data.Location WHERE uid = 'LOC-WARE-001'")
	do $$$AssertTrue(rs.%Next(), "the warehouse location exists")
	do $$$AssertEquals(+rs.%Get("latitude"), 40.26407)
	do $$$AssertEquals(+rs.%Get("longitude"), -76.79541)
	do $$$AssertEquals(rs.%Get("name"), "CrunchCo Distribution Center")
}

/// Non-empty lines after the header.
ClassMethod DataLines(path As %String) As %Integer
{
	set stream = ##class(%Stream.FileCharacter).%New(), n = -1
	do stream.LinkToFile(path)
	while 'stream.AtEnd {
		set line = $zstrip(stream.ReadLine(), "<>W")
		if line '= "" set n = n + 1
	}
	quit $select(n < 0:0, 1:n)
}

}
