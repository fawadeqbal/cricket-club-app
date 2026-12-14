import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { IsObject, IsOptional, IsString, MaxLength } from 'class-validator';

/** May this camera page publish video now? (relay_check) */
export class RelayCheckDto {
  @ApiProperty({ maxLength: 64 })
  @IsString()
  @MaxLength(64)
  token: string;

  @ApiPropertyOptional({
    nullable: true,
    description: 'The device key the page published with (secure links)',
  })
  @IsOptional()
  @IsString()
  @MaxLength(512)
  key?: string | null;
}

/** May this drone stream? (drone_check) */
export class DroneCheckDto {
  @ApiProperty({ maxLength: 64 })
  @IsString()
  @MaxLength(64)
  key: string;
}

/** A camera link the studio draws. */
export class StudioTokenDto {
  @ApiProperty({ maxLength: 64 })
  @IsString()
  @MaxLength(64)
  token: string;
}

/** What the studio is showing, for the scorer's phone (studio_report). */
export class StudioReportDto extends StudioTokenDto {
  @ApiPropertyOptional({
    nullable: true,
    description:
      'Free-form: background, output, web, targets, drone, drone_state ...',
  })
  @IsOptional()
  @IsObject()
  state?: Record<string, unknown> | null;
}
