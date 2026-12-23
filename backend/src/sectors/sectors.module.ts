import { Module } from '@nestjs/common';
import { SalesModule } from '../sales/sales.module';
import { StockModule } from '../stock/stock.module';
import { BoutiqueController } from './boutique/boutique.controller';
import { BoutiqueService } from './boutique/boutique.service';
import { PharmacyController } from './pharmacy/pharmacy.controller';
import { PharmacyService } from './pharmacy/pharmacy.service';
import { RestaurantController } from './restaurant/restaurant.controller';
import { RestaurantService } from './restaurant/restaurant.service';
import { SectorDataService } from './sector-data.service';
import { SupermarketController } from './supermarket/supermarket.controller';
import { SupermarketService } from './supermarket/supermarket.service';
import {
  HardwareController,
  SaleUnitsController,
  WholesaleController,
} from './trade/trade.controller';
import { TradeService } from './trade/trade.service';

/** Extensions sectorielles : chacune est inaccessible (403) hors du contrat de l'installation. */
@Module({
  imports: [StockModule, SalesModule],
  controllers: [
    BoutiqueController,
    SupermarketController,
    PharmacyController,
    RestaurantController,
    SaleUnitsController,
    HardwareController,
    WholesaleController,
  ],
  providers: [
    BoutiqueService,
    SupermarketService,
    PharmacyService,
    RestaurantService,
    TradeService,
    SectorDataService,
  ],
  exports: [SectorDataService],
})
export class SectorsModule {}
