import { ApiProperty } from '@nestjs/swagger';
import { IsISO8601 } from 'class-validator';

export class PublicRecentQuery {
  @ApiProperty({
    description: 'Cards changed at or after this time',
    example: '2026-12-01T00:00:00Z',
  })
  @IsISO8601()
  since: string;
}
