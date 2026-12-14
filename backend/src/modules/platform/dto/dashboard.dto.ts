import { ApiPropertyOptional } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import { IsInt, IsOptional } from 'class-validator';

export class DashboardQuery {
  @ApiPropertyOptional({
    default: 7,
    minimum: 1,
    maximum: 365,
    description: 'Days to compare with the days before; kept within 1..365',
  })
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  days?: number;
}
