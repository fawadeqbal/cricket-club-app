import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import {
  IsBoolean,
  IsEmail,
  IsInt,
  IsOptional,
  IsString,
  Matches,
  Max,
  MaxLength,
  Min,
  ValidateIf,
} from 'class-validator';
import { present, trim } from '../../platform/dto/transforms.js';

/** `address` or `Name <address>`. */
const SENDER =
  /^(?:[^<>]{1,100} <[^\s<>@]+@[^\s<>@]+\.[^\s<>@]+>|[^\s<>@]+@[^\s<>@]+\.[^\s<>@]+)$/;
const HOST =
  /^[A-Za-z0-9]([A-Za-z0-9-]{0,62}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,62}[A-Za-z0-9])?)*$/;

/** The SMTP server sign-in codes and other email go out through. */
export class SaveEmailDto {
  @ApiProperty({ example: 'smtp.gmail.com' })
  @Transform(trim)
  @IsString()
  @MaxLength(253)
  @Matches(HOST, { message: 'Give the mail server name, like smtp.gmail.com' })
  host: string;

  @ApiProperty({ example: 587 })
  @IsInt()
  @Min(1)
  @Max(65535)
  port: number;

  @ApiProperty({ description: 'TLS from the start (port 465)', example: false })
  @IsBoolean()
  secure: boolean;

  @ApiProperty({
    description: 'Sign-in name; empty when the server needs none',
    example: 'you@gmail.com',
  })
  @Transform(trim)
  @IsString()
  @MaxLength(320)
  user: string;

  @ApiPropertyOptional({
    description: 'Leave out (or empty) to keep the saved one',
  })
  @ValidateIf(present)
  @IsString()
  @MaxLength(500)
  password?: string;

  @ApiProperty({ example: 'Cricket Club Manager <you@gmail.com>' })
  @Transform(trim)
  @IsString()
  @MaxLength(320)
  @Matches(SENDER, {
    message: 'Give the sender as an email address, or Name <address>',
  })
  from: string;
}

/** The Firebase service account that sends push notifications to phones. */
export class SavePushDto {
  @ApiProperty({ description: "The service account JSON file's whole text" })
  @IsString()
  @MaxLength(20_000)
  serviceAccount: string;
}

/** The Meta app that connects Facebook pages and makes live videos. */
export class SaveFacebookDto {
  @ApiProperty({ example: '1834097141073592' })
  @Transform(trim)
  @IsString()
  @Matches(/^\d{5,25}$/, {
    message: 'The App ID is a number, like 1834097141073592',
  })
  appId: string;

  @ApiPropertyOptional({
    description: 'Leave out (or empty) to keep the saved one',
  })
  @ValidateIf(present)
  @Transform(trim)
  @IsString()
  @MaxLength(200)
  appSecret?: string;
}

/** Where to send the test email (default: the signed-in admin's address). */
export class TestEmailDto {
  @ApiPropertyOptional({ example: 'you@example.com' })
  @IsOptional()
  @Transform(trim)
  @IsEmail({}, { message: 'Give an email address' })
  @MaxLength(320)
  to?: string;
}
