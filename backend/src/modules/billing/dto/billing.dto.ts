import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { IsIn, IsOptional, IsString, MaxLength } from 'class-validator';

export const PERIODS = ['month', 'year'] as const;

export class QuoteDto {
  @ApiProperty({ enum: PERIODS })
  @IsIn(PERIODS)
  period: 'month' | 'year';

  @ApiPropertyOptional({
    description: 'A promo code or another club’s invite code',
    example: 'WINTER20',
  })
  @IsOptional()
  @IsString()
  @MaxLength(100)
  code?: string;
}

export class SubmitPaymentDto {
  @ApiProperty({ enum: PERIODS })
  @IsIn(PERIODS)
  period: 'month' | 'year';

  @ApiPropertyOptional({
    description:
      'How the club paid (Easypaisa, JazzCash, bank). Kept to 40 characters.',
  })
  @IsOptional()
  @IsString()
  @MaxLength(200)
  method?: string;

  @ApiProperty({
    description: 'Name of the person who paid (2 to 80 characters)',
  })
  @IsString()
  @MaxLength(200)
  payerName: string;

  @ApiPropertyOptional({ description: 'Number the money was sent from' })
  @IsOptional()
  @IsString()
  @MaxLength(60)
  payerNumber?: string;

  @ApiProperty({
    description:
      'The receipt photo, as returned by POST /clubs/:clubId/billing/receipts (<clubId>/<file>)',
  })
  @IsString()
  @MaxLength(300)
  receiptPath: string;

  @ApiPropertyOptional({ description: 'A promo or invite code' })
  @IsOptional()
  @IsString()
  @MaxLength(100)
  code?: string;
}

export class CodeDto {
  @ApiProperty({ example: 'FREE30' })
  @IsString()
  @MaxLength(100)
  code: string;
}
