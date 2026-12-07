/// IRIS BI cube over the SCO inventory lots that have stock (SC.Data.ProductInventory with quantity
/// above 0, one fact per lot), with an expiry status computed against the as-of date (see
/// <class>HGuard.AsOf</class>). Because the status is computed when facts are built,
/// <method>HGuard.AsOf.Refresh</method> rebuilds this cube whenever the effective as-of date changes.
/// The listing makes the cube usable by SCO issue KPIs, which need one.
Class HGuard.Cube.LotExpiry Extends %DeepSee.CubeDefinition [ DependsOn = HGuard.AsOf ]
{

/// Rebuild when the as-of date changes.
Parameter ASOFDEPENDENT = 1;

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee"
  name="HGuardLotExpiry" displayName="Lot expiry (as-of date)"
  sourceClass="SC.Data.ProductInventory" countMeasureName="%COUNT"
  buildRestriction="quantity > 0">
  <dimension name="ExpiryStatus" displayName="Expiry status" type="data">
    <hierarchy name="H1">
      <level name="Status" displayName="Status"
        sourceExpression="##class(HGuard.AsOf).ExpiryStatus(%source.expirationDate)"/>
    </hierarchy>
  </dimension>
  <dimension name="DaysLeft" displayName="Days left" type="data">
    <hierarchy name="H1">
      <level name="Range" displayName="Days left"
        sourceExpression="##class(HGuard.AsOf).DaysLeft(%source.expirationDate)"
        rangeExpression="(,0]:expired;[1,7]:1-7;[8,21]:8-21;[22,60]:22-60;[61,):61+;"
        nullReplacement="no date"/>
    </hierarchy>
  </dimension>
  <dimension name="Product" displayName="Product" type="data">
    <hierarchy name="H1">
      <level name="ProductId" displayName="Product" sourceProperty="productId"/>
    </hierarchy>
  </dimension>
  <dimension name="Site" displayName="Site" type="data">
    <hierarchy name="H1">
      <level name="LocationId" displayName="Site" sourceProperty="siteLocationId"/>
    </hierarchy>
  </dimension>
  <measure name="Quantity" displayName="Quantity" sourceProperty="quantity" aggregate="SUM" type="number"/>
  <listing name="Lots" displayName="Lots" fieldList="uid,productId,siteLocationId,quantity,expirationDate"/>
</cube>
}

}
