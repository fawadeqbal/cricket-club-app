import { ApiPropertyOptional } from '@nestjs/swagger';
import { IsOptional, IsString, MaxLength } from 'class-validator';

/** What the app tells us about the device, shown in "Security & devices". */
export class DeviceDto {
  @ApiPropertyOptional({
    description: 'Random id the app keeps on the device',
    maxLength: 64,
  })
  @IsOptional()
  @IsString()
  @MaxLength(64)
  key?: string;

  @ApiPropertyOptional({ example: 'Samsung Galaxy A54', maxLength: 80 })
  @IsOptional()
  @IsString()
  @MaxLength(80)
  name?: string;

  @ApiPropertyOptional({ example: 'android', maxLength: 20 })
  @IsOptional()
  @IsString()
  @MaxLength(20)
  platform?: string;

  @ApiPropertyOptional({ example: 'Android 14', maxLength: 40 })
  @IsOptional()
  @IsString()
  @MaxLength(40)
  os?: string;

  @ApiPropertyOptional({ example: '1.0.2', maxLength: 20 })
  @IsOptional()
  @IsString()
  @MaxLength(20)
  appVersion?: string;
}

export interface DeviceInfo {
  key: string;
  name: string;
  platform: string;
  os: string;
  appVersion: string;
}

export function toDeviceInfo(d: DeviceDto | undefined): DeviceInfo {
  const clean = (v: string | undefined, n: number) =>
    (v ?? '').trim().slice(0, n);
  return {
    key: clean(d?.key, 64),
    name: clean(d?.name, 80),
    platform: clean(d?.platform, 20),
    os: clean(d?.os, 40),
    appVersion: clean(d?.appVersion, 20),
  };
}
