import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import {
  IsInt,
  IsOptional,
  IsString,
  Max,
  MaxLength,
  Min,
} from 'class-validator';

// The legacy functions took Postgres integers and clamped them to their
// ranges (days 1..365, page >= 1, page size 1..500), so out-of-range numbers
// are clamped by the service rather than refused here.
const INT_MIN = -2_147_483_648;
const INT_MAX = 2_147_483_647;

export class SiteReportQuery {
  @ApiPropertyOptional({ default: 7, minimum: 1, maximum: 365 })
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(INT_MIN)
  @Max(INT_MAX)
  days?: number;
}

export class SiteVisitsQuery extends SiteReportQuery {
  @ApiPropertyOptional({ default: 1, minimum: 1 })
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(INT_MIN)
  @Max(INT_MAX)
  page?: number;

  @ApiPropertyOptional({ default: 20, minimum: 1, maximum: 500 })
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(INT_MIN)
  @Max(INT_MAX)
  pageSize?: number;

  @ApiPropertyOptional({
    enum: ['downloaded', 'clicked', 'reading', 'left'],
    description: 'Only visits that did this',
  })
  @IsOptional()
  @IsString()
  @MaxLength(40)
  did?: string;

  @ApiPropertyOptional({ description: 'Only visits from this source' })
  @IsOptional()
  @IsString()
  @MaxLength(200)
  source?: string;

  @ApiPropertyOptional({
    description:
      'Search in city, region, country, landing page, campaign, source',
  })
  @IsOptional()
  @IsString()
  @MaxLength(200)
  q?: string;
}

/** What the website sends (documentation only: junk is dropped, never refused). */
export class SiteTrackDoc {
  @ApiProperty({ enum: ['view', 'click', 'leave'] }) k: string;
  @ApiProperty({ example: 'v_k3j9x0q1w2e3', description: 'Visit id' })
  v: string;
  @ApiProperty({ example: 'u_a8s7d6f5g4h3', description: 'Visitor id' })
  u: string;
  @ApiPropertyOptional({
    example: '/pricing/?utm_source=wa',
    description: "Path (with the query on a visit's first view)",
  })
  p?: string;
  @ApiPropertyOptional({ description: 'Referrer (first view)' }) r?: string;
  @ApiPropertyOptional({ example: 'en-PK' }) l?: string;
  @ApiPropertyOptional({ description: "The site's host name" }) h?: string;
  @ApiPropertyOptional({ description: 'Country from the time zone' })
  c?: string;
  @ApiPropertyOptional({ description: 'Button pressed (click)' }) b?: string;
  @ApiPropertyOptional({ enum: ['download', 'apk', 'play'] }) t?: string;
  @ApiPropertyOptional({ description: 'Seconds on the site (leave)' })
  s?: number;
}
