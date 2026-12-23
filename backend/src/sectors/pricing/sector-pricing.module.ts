import { Global, Module } from '@nestjs/common';
import { SectorPricingService } from './sector-pricing.service';

@Global()
@Module({ providers: [SectorPricingService], exports: [SectorPricingService] })
export class SectorPricingModule {}
